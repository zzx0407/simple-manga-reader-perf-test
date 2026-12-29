import Foundation

struct MangaFolderScanResult: Sendable {
    let items: [FolderItem]
    let error: String?
}

/// 漫画目录扫描：后台枚举目录、判断子文件夹是否为图片文件夹，并带短时内存缓存，
/// 从子文件夹返回上一级时不用重新枚举整个目录。
enum MangaFolderScanner {
    private struct CacheEntry {
        let items: [FolderItem]
        let error: String?
        let modificationDate: Date?
        let fileSize: Int?
        let createdAt: Date
    }

    private final class Cache {
        private let lock = NSLock()
        private var entries: [String: CacheEntry] = [:]

        func get(_ key: String) -> CacheEntry? {
            lock.lock()
            defer { lock.unlock() }
            return entries[key]
        }

        func set(_ entry: CacheEntry, for key: String) {
            lock.lock()
            entries[key] = entry
            lock.unlock()
        }

        func removeAll() {
            lock.lock()
            entries.removeAll()
            lock.unlock()
        }
    }

    private static let cache = Cache()
    private static let cacheTTL: TimeInterval = 20

    static func clearCache() {
        cache.removeAll()
    }

    static func scan(folder: URL, useCache: Bool = true) -> MangaFolderScanResult {
        let key = folder.standardizedFileURL.path
        let signature = directorySignature(of: folder)
        if useCache, let cached = cache.get(key),
           cached.modificationDate == signature.date,
           cached.fileSize == signature.size,
           Date().timeIntervalSince(cached.createdAt) < cacheTTL {
            return MangaFolderScanResult(items: cached.items, error: cached.error)
        }

        let result = scanUncached(folder: folder)
        cache.set(
            CacheEntry(
                items: result.items,
                error: result.error,
                modificationDate: signature.date,
                fileSize: signature.size,
                createdAt: Date()
            ),
            for: key
        )
        return result
    }

    private static func directorySignature(of url: URL) -> (date: Date?, size: Int?) {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        return (values?.contentModificationDate, values?.fileSize)
    }

    private static func scanUncached(folder: URL) -> MangaFolderScanResult {
        func directImageExists(in subfolder: URL) -> Bool {
            let children = (try? FileManager.default.contentsOfDirectory(
                at: subfolder,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            for child in children {
                guard MangaFileOrder.imageExtensions.contains(child.pathExtension.lowercased()) else { continue }
                if MangaFileOrder.isJunk(relativePath: child.lastPathComponent) { continue }
                let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if !isDir { return true }
            }
            return false
        }

        do {
            let urls = try FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
            var result: [FolderItem] = []
            result.reserveCapacity(urls.count)
            for child in urls {
                if Task.isCancelled { return MangaFolderScanResult(items: [], error: nil) }
                let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir {
                    let hasDirectImage = directImageExists(in: child)
                    result.append(FolderItem(url: child, kind: hasDirectImage ? .imageFolder : .directory))
                } else {
                    let ext = child.pathExtension.lowercased()
                    if ext == "zip" || ext == "cbz" {
                        result.append(FolderItem(url: child, kind: .archive))
                    } else if ext == "pdf" {
                        result.append(FolderItem(url: child, kind: .pdf))
                    } else if ext == "epub" {
                        result.append(FolderItem(url: child, kind: .epub))
                    }
                }
            }

            // 文件夹在前，再按与正文一致的自然排序规则排名称。
            let directories = result.filter(\.isDirectory)
            let files = result.filter { !$0.isDirectory }
            let sortedDirectoryURLs = MangaFileOrder.sortedURLs(directories.map(\.url), relativeTo: folder)
            let sortedFileURLs = MangaFileOrder.sortedURLs(files.map(\.url), relativeTo: folder)
            var kindByURL: [URL: FolderItemKind] = [:]
            for item in result { kindByURL[item.url] = item.kind }
            let sortedItems = (sortedDirectoryURLs + sortedFileURLs).compactMap { url -> FolderItem? in
                guard let kind = kindByURL[url] else { return nil }
                return FolderItem(url: url, kind: kind)
            }
            return MangaFolderScanResult(items: sortedItems, error: nil)
        } catch {
            return MangaFolderScanResult(items: [], error: error.localizedDescription)
        }
    }
}