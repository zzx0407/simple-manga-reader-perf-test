import UIKit
import CoreGraphics
import ImageIO
import CryptoKit
import ZIPFoundation

/// 为文件夹列表生成并缓存 ZIP / PDF / EPUB / 图片文件夹的封面缩略图。
@MainActor
final class CoverStore: ObservableObject {
    /// 用 NSCache 做内存上限管理：最多 240 张，并在系统内存吃紧时自动回收。
    private let memory = NSCache<NSString, UIImage>()
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private var failed: Set<String> = []
    private let cacheDirectory: URL

    init() {
        memory.countLimit = 240
        memory.totalCostLimit = 128 * 1024 * 1024
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        cacheDirectory = base.appendingPathComponent("SimpleMangaReaderCovers", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    }

    func image(for url: URL) -> UIImage? {
        memory.object(forKey: url.standardizedFileURL.path as NSString)
    }

    /// 兼容旧调用：后台发起加载，完成后更新内存缓存。
    func loadCover(for url: URL) {
        Task { _ = await cover(for: url) }
    }

    /// 异步取封面。同一个路径的并发请求会合并成一次生成，不再让整个列表跟着全局字典刷新。
    func cover(for url: URL) async -> UIImage? {
        let key = url.standardizedFileURL.path
        let cacheKey = key as NSString
        if let cached = memory.object(forKey: cacheKey) {
            return cached
        }
        if let task = inflight[key] {
            return await task.value
        }
        if failed.contains(key) {
            return nil
        }

        let cacheURL = cacheDirectory.appendingPathComponent(Self.cacheFileName(for: key))
        let task = Task.detached(priority: .utility) { () -> UIImage? in
            // 磁盘缓存也用 ImageIO 在后台强制解码，避免图片展示时才在主线程懒解码。
            if let cached = Self.downsampledImage(at: cacheURL, maxPixel: 300) {
                return cached
            }
            let image = Self.makeCover(for: url)
            if let image {
                Self.writeDiskCacheInBackground(image, to: cacheURL)
            }
            return image
        }
        inflight[key] = task
        let generated = await task.value
        inflight.removeValue(forKey: key)
        if let generated {
            let cost = generated.cgImage.map { $0.bytesPerRow * $0.height } ?? 1
            memory.setObject(generated, forKey: cacheKey, cost: max(cost, 1))
        } else {
            failed.insert(key)
        }
        return generated
    }

    nonisolated private static func cacheFileName(for key: String) -> String {
        let digest = SHA256.hash(data: Data(key.utf8))
        return digest.map { String(format: "%02x", $0) }.joined() + ".jpg"
    }

    nonisolated private static func makeCover(for url: URL) -> UIImage? {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" {
            guard let handle = PDFDocumentHandle(url: url) else { return nil }
            return PageRenderer.render(
                source: .pdf(handle),
                index: 0,
                autoCrop: false,
                smoothing: true,
                viewport: CGSize(width: 240, height: 320)
            )
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            // 只找排序后的第一张图，不需要把整个图片文件夹完整排序。
            guard let first = MangaFileOrder.firstImage(in: url) else { return nil }
            return downsampledImage(at: first, maxPixel: 300)
        }
        if ext == "zip" || ext == "cbz" {
            return makeZipCover(from: url)
        }
        if ext == "epub" {
            return makeEpubCover(from: url)
        }
        return nil
    }

    nonisolated private static func makeZipCover(from url: URL) -> UIImage? {
        guard let archive = Archive(url: url, accessMode: .read) else { return nil }

        // 单次遍历直接记住排序最靠前的图片，避免收集全部候选再排序。
        var firstEntry: Entry?
        for entry in archive {
            guard entry.type == .file else { continue }
            let path = entry.path
            if MangaFileOrder.isJunk(relativePath: path) { continue }
            let ext = (path as NSString).pathExtension.lowercased()
            guard MangaFileOrder.imageExtensions.contains(ext) else { continue }
            if let current = firstEntry {
                if MangaFileOrder.comparePaths(path, current.path) == .orderedAscending {
                    firstEntry = entry
                }
            } else {
                firstEntry = entry
            }
        }
        guard let first = firstEntry else { return nil }

        var data = Data()
        do {
            _ = try archive.extract(first, skipCRC32: true) { chunk in
                data.append(chunk)
            }
        } catch {
            return nil
        }
        return downsampledImage(from: data, maxPixel: 300)
    }

    nonisolated private static func makeEpubCover(from url: URL) -> UIImage? {
        guard let archive = Archive(url: url, accessMode: .read) else { return nil }
        // 优先读取 OPF 中标记的 cover-image；找不到时退回第一张图片
        var entries: [Entry] = []
        for entry in archive {
            guard entry.type == .file else { continue }
            if MangaFileOrder.isJunk(relativePath: entry.path) { continue }
            entries.append(entry)
        }
        if let coverEntry = EpubParser.coverEntry(in: archive, entries: entries),
           let data = extractData(archive: archive, entry: coverEntry),
           let image = downsampledImage(from: data, maxPixel: 300) {
            return image
        }
        let imageEntries: [Entry] = entries.filter { entry in
            let ext = (entry.path as NSString).pathExtension.lowercased()
            return MangaFileOrder.imageExtensions.contains(ext)
        }
        guard let first = imageEntries.min(by: { a, b in
            MangaFileOrder.comparePaths(a.path, b.path) == .orderedAscending
        }), let data = extractData(archive: archive, entry: first) else { return nil }
        return downsampledImage(from: data, maxPixel: 300)
    }

    nonisolated static func extractData(archive: Archive, entry: Entry, maxBytes: Int = 20_000_000) -> Data? {
        var data = Data()
        do {
            _ = try archive.extract(entry, skipCRC32: true) { chunk in
                if data.count < maxBytes {
                    data.append(chunk)
                }
            }
        } catch {
            return nil
        }
        return data.isEmpty ? nil : data
    }

    nonisolated private static func writeDiskCacheInBackground(_ image: UIImage, to cacheURL: URL) {
        Task.detached(priority: .utility) {
            guard let data = image.jpegData(compressionQuality: 0.82) else { return }
            try? data.write(to: cacheURL, options: .atomic)
        }
    }

    nonisolated private static func downsampledImage(at url: URL, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return downsampledImage(from: source, maxPixel: maxPixel)
    }

    nonisolated private static func downsampledImage(from data: Data, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return downsampledImage(from: source, maxPixel: maxPixel)
    }

    nonisolated private static func downsampledImage(from source: CGImageSource, maxPixel: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}