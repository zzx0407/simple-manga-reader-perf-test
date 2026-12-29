import XCTest
import UIKit
import ImageIO
import ZIPFoundation
@testable import SimpleMangaReader

final class PerformanceBenchmarks: XCTestCase {
    func testRunAllBenchmarks() async throws {
        try await runAllOnMain()
    }

    @MainActor
    private func runAllOnMain() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("perf-bench-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        var metrics: [String: Double] = [:]
        var notes: [String: String] = [:]

        // 1) 图片收集 + 自然排序：3000 个文件，60 个子目录
        let sortRoot = root.appendingPathComponent("sort-root", isDirectory: true)
        try fm.createDirectory(at: sortRoot, withIntermediateDirectories: true)
        let dummyData = Data([0xFF])
        for dirIndex in 0..<60 {
            let dir = sortRoot.appendingPathComponent(String(format: "第%02d卷", dirIndex), isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for fileIndex in 0..<50 {
                let name = String(format: "第%02d卷_%03d.jpg", dirIndex + 1, fileIndex + 1)
                fm.createFile(atPath: dir.appendingPathComponent(name).path, contents: dummyData)
            }
        }
        var collectedCount = 0
        let collectMs = try averageMs(iterations: 3) {
            autoreleasepool {
                let urls = MangaFileOrder.collectImages(in: sortRoot)
                collectedCount = urls.count
            }
        }
        XCTAssertEqual(collectedCount, 3000)
        metrics["collect_images_3000_files"] = collectMs

        // 2) 旧版目录扫描逻辑（当前 v3.2.0 FolderView.load 的同款实现）
        let scanRoot = root.appendingPathComponent("scan-root", isDirectory: true)
        try fm.createDirectory(at: scanRoot, withIntermediateDirectories: true)
        for dirIndex in 0..<60 {
            let dir = scanRoot.appendingPathComponent(String(format: "文件夹%02d", dirIndex), isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for fileIndex in 0..<30 {
                fm.createFile(atPath: dir.appendingPathComponent("page-\(fileIndex).jpg").path, contents: dummyData)
            }
            let sub = dir.appendingPathComponent("子目录", isDirectory: true)
            try fm.createDirectory(at: sub, withIntermediateDirectories: true)
            fm.createFile(atPath: sub.appendingPathComponent("readme.txt").path, contents: dummyData)
        }
        var scannedCount = 0
        let scanMs = try averageMs(iterations: 3) {
            autoreleasepool {
                scannedCount = legacyScanFolder(scanRoot)
            }
        }
        XCTAssertEqual(scannedCount, 60)
        metrics["folder_scan_60x30_legacy"] = scanMs

        // 3) 自动裁剪算法：预解码 2400×3600
        let cropImage = try makeTestPage(width: 2400, height: 3600, margin: 180)
        guard let cropCG = cropImage.cgImage else { XCTFail("无法生成裁剪测试图"); return }
        let cropRect = AutoCrop.cropRect(for: cropCG)
        XCTAssertNotNil(cropRect)
        let autocropMs = try averageMs(iterations: 15) {
            autoreleasepool {
                _ = AutoCrop.cropRect(for: cropCG)
            }
        }
        metrics["autocrop_2400x3600"] = autocropMs

        // 4) 页面渲染测试数据：8 页 1600×2400 + 1 页 3000×4500
        let pagesDir = root.appendingPathComponent("pages", isDirectory: true)
        try fm.createDirectory(at: pagesDir, withIntermediateDirectories: true)
        var pageURLs: [URL] = []
        for i in 0..<8 {
            let url = pagesDir.appendingPathComponent(String(format: "page-%02d.jpg", i))
            let image = try makeTestPage(width: 1600, height: 2400, margin: 110)
            guard let data = image.jpegData(compressionQuality: 0.88) else { XCTFail("JPEG 编码失败"); return }
            try data.write(to: url)
            pageURLs.append(url)
        }
        let largeURL = pagesDir.appendingPathComponent("large.jpg")
        let largeData = try makeTestPage(width: 3000, height: 4500, margin: 220).jpegData(compressionQuality: 0.88)!
        try largeData.write(to: largeURL)

        let viewport = CGSize(width: 1206, height: 2622)
        let source = PageSource.images(pageURLs)

        // 冷渲染：非平滑（ImageIO 直接缩略解码 + 自动裁剪）
        var plainTimes: [Double] = []
        for index in pageURLs.indices {
            let start = CFAbsoluteTimeGetCurrent()
            let image = PageRenderer.render(source: source, index: index, autoCrop: true, smoothing: false, viewport: viewport)
            plainTimes.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
            XCTAssertNotNil(image)
            if let image { notes["plain_size_\(index)"] = "\(Int(image.size.width))x\(Int(image.size.height))" }
        }
        metrics["page_render_cold_plain_1600x2400"] = plainTimes.reduce(0, +) / Double(plainTimes.count)

        // 冷渲染：平滑（2x 解码 + 裁剪 + Lanczos）
        var smoothTimes: [Double] = []
        for index in pageURLs.indices {
            let start = CFAbsoluteTimeGetCurrent()
            let image = PageRenderer.render(source: source, index: index, autoCrop: true, smoothing: true, viewport: viewport)
            smoothTimes.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
            XCTAssertNotNil(image)
            if let image { notes["smooth_size_\(index)"] = "\(Int(image.size.width))x\(Int(image.size.height))" }
        }
        metrics["page_render_cold_smooth_1600x2400"] = smoothTimes.reduce(0, +) / Double(smoothTimes.count)

        // 同一页重复渲染（翻回已看过的页 / 重进当前页）
        _ = PageRenderer.render(source: source, index: 0, autoCrop: true, smoothing: true, viewport: viewport)
        let repeatMs = try averageMs(iterations: 12) {
            autoreleasepool {
                _ = PageRenderer.render(source: source, index: 0, autoCrop: true, smoothing: true, viewport: viewport)
            }
        }
        metrics["page_render_repeat_smooth_1600x2400"] = repeatMs

        // 大图首次冷渲染
        let largeStart = CFAbsoluteTimeGetCurrent()
        let largeRendered = PageRenderer.render(source: .images([largeURL]), index: 0, autoCrop: true, smoothing: true, viewport: viewport)
        metrics["page_render_first_large_3000x4500"] = (CFAbsoluteTimeGetCurrent() - largeStart) * 1000
        XCTAssertNotNil(largeRendered)

        // 5) 图片文件夹封面：每本 800 个文件，首张是真实 JPEG
        // 清掉旧封面缓存，避免磁盘缓存命中
        if let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first {
            try? fm.removeItem(at: caches.appendingPathComponent("SimpleMangaReaderCovers", isDirectory: true))
        }
        let coverStore = CoverStore()
        var coverTimes: [Double] = []
        for i in 0..<3 {
            let folder = root.appendingPathComponent("cover-book-\(i)", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let firstURL = folder.appendingPathComponent("00.jpg")
            let firstData = try makeTestPage(width: 1600, height: 2400, margin: 100).jpegData(compressionQuality: 0.85)!
            try firstData.write(to: firstURL)
            for j in 1..<800 {
                fm.createFile(atPath: folder.appendingPathComponent(String(format: "page-%04d.jpg", j)).path, contents: dummyData)
            }
            let start = CFAbsoluteTimeGetCurrent()
            coverStore.loadCover(for: folder)
            while coverStore.image(for: folder) == nil {
                if CFAbsoluteTimeGetCurrent() - start > 20 { break }
                try? await Task.sleep(nanoseconds: 2_000_000)
            }
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
            XCTAssertNotNil(coverStore.image(for: folder), "图片文件夹封面生成超时")
            coverTimes.append(elapsed)
        }
        metrics["cover_load_imagefolder_800_files"] = coverTimes.reduce(0, +) / Double(coverTimes.count)

        // 6) ZIP 解压：40 页 600×900 JPEG
        let zipPagesDir = root.appendingPathComponent("zip-pages", isDirectory: true)
        try fm.createDirectory(at: zipPagesDir, withIntermediateDirectories: true)
        for i in 0..<40 {
            let url = zipPagesDir.appendingPathComponent(String(format: "page-%03d.jpg", i))
            let data = try makeTestPage(width: 600, height: 900, margin: 40).jpegData(compressionQuality: 0.78)!
            try data.write(to: url)
        }
        let zipURL = root.appendingPathComponent("book.zip")
        try fm.zipItem(at: zipPagesDir, to: zipURL, shouldKeepParent: false)
        var zipTimes: [Double] = []
        for i in 0..<3 {
            let dest = root.appendingPathComponent("zip-out-\(i)", isDirectory: true)
            try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            let start = CFAbsoluteTimeGetCurrent()
            try fm.unzipItem(at: zipURL, to: dest)
            zipTimes.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
            let extracted = MangaFileOrder.collectImages(in: dest)
            XCTAssertEqual(extracted.count, 40)
        }
        metrics["zip_unzip_40_pages_legacy"] = zipTimes.reduce(0, +) / Double(zipTimes.count)

        notes["zip_bytes"] = "\((try? fm.attributesOfItem(atPath: zipURL.path)[.size] as? Int) ?? 0)"
        notes["device"] = "\(UIDevice.current.model) / iOS \(UIDevice.current.systemVersion)"
        notes["cpu_count"] = "\(ProcessInfo.processInfo.activeProcessorCount)"
        notes["viewport"] = "1206x2622"

        let payload: [String: Any] = [
            "metrics_ms": metrics,
            "notes": notes
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        let json = String(data: data, encoding: .utf8) ?? "{}"
        print("PERF_JSON_BEGIN")
        print(json)
        print("PERF_JSON_END")
    }

    @MainActor
    private func averageMs(iterations: Int, _ block: () -> Void) throws -> Double {
        var total = 0.0
        for _ in 0..<iterations {
            let start = CFAbsoluteTimeGetCurrent()
            autoreleasepool {
                block()
            }
            total += (CFAbsoluteTimeGetCurrent() - start) * 1000
        }
        return total / Double(iterations)
    }

    private func makeTestPage(width: Int, height: Int, margin: CGFloat) throws -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: width, height: height)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let content = CGRect(x: margin, y: margin, width: CGFloat(width) - margin * 2, height: CGFloat(height) - margin * 2)
            UIColor(red: 0.10, green: 0.25, blue: 0.55, alpha: 1).setFill()
            ctx.fill(content)
            UIColor(red: 0.95, green: 0.72, blue: 0.18, alpha: 1).setFill()
            ctx.fill(CGRect(x: content.minX + content.width * 0.12, y: content.minY + content.height * 0.10, width: content.width * 0.55, height: content.height * 0.28))
            UIColor(red: 0.80, green: 0.25, blue: 0.20, alpha: 1).setFill()
            ctx.fill(CGRect(x: content.minX + content.width * 0.38, y: content.minY + content.height * 0.55, width: content.width * 0.48, height: content.height * 0.30))
        }
    }

    /// 与 v3.2.0 FolderView.load 中一致的目录扫描逻辑，用于基线对比。
    @MainActor
    private func legacyScanFolder(_ folder: URL) -> Int {
        func directImageExists(in subfolder: URL) -> Bool {
            let children = (try? FileManager.default.contentsOfDirectory(
                at: subfolder,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            for child in children {
                if MangaFileOrder.isJunk(relativePath: child.lastPathComponent) { continue }
                let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir { continue }
                if MangaFileOrder.imageExtensions.contains(child.pathExtension.lowercased()) { return true }
            }
            return false
        }
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        var result = 0
        for child in urls {
            let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                _ = directImageExists(in: child)
                result += 1
            }
        }
        return result
    }
}