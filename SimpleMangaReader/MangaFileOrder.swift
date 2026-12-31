import Foundation

/// 正文阅读和列表封面共用的图片收集/排序规则，避免两处不一致导致“列表有封面、打开却跳过封面”。
enum MangaFileOrder {
    private struct CollectionCacheEntry {
        let urls: [URL]
        let modificationDate: Date?
        let fileSize: Int?
        let createdAt: Date
    }

    private final class CollectionCache {
        private let lock = NSLock()
        private var entries: [String: CollectionCacheEntry] = [:]

        func get(_ key: String) -> CollectionCacheEntry? {
            lock.lock()
            defer { lock.unlock() }
            return entries[key]
        }

        func set(_ entry: CollectionCacheEntry, for key: String) {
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

    private static let collectionCache = CollectionCache()
    private static let collectionCacheTTL: TimeInterval = 20

    static func clearCollectionCache() {
        collectionCache.removeAll()
    }

    private static func directorySignature(of url: URL) -> (date: Date?, size: Int?) {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        return (values?.contentModificationDate, values?.fileSize)
    }

    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "webp", "gif", "bmp",
        "tif", "tiff", "heic", "heif", "avif"
    ]

    static func isJunk(relativePath path: String) -> Bool {
        if path.hasPrefix("__MACOSX/") || path.contains("/__MACOSX/") { return true }
        let name: Substring
        if let slash = path.lastIndex(of: "/") {
            name = path[path.index(after: slash)...]
        } else {
            name = path[...]
        }
        if name == ".DS_Store" || name.hasPrefix("._") { return true }
        return false
    }

    static func isHidden(relativePath path: String) -> Bool {
        var index = path.startIndex
        let end = path.endIndex
        while index < end {
            if path[index] == "/" {
                index = path.index(after: index)
                continue
            }
            let componentStart = index
            while index < end, path[index] != "/" {
                index = path.index(after: index)
            }
            let component = path[componentStart..<index]
            if component.first == ".", component != ".", component != ".." {
                return true
            }
        }
        return false
    }

    /// 规则：隐藏路径（常是封面）优先，其余按 Finder 自然排序。
    static func comparePaths(_ a: String, _ b: String) -> ComparisonResult {
        let ah = isHidden(relativePath: a)
        let bh = isHidden(relativePath: b)
        if ah != bh {
            return ah ? .orderedAscending : .orderedDescending
        }
        return compareNatural(a, b, Array(a.utf16), Array(b.utf16))
    }

    static func sortedURLs(_ urls: [URL], relativeTo base: URL? = nil) -> [URL] {
        let basePath = base?.standardizedFileURL.path ?? ""
        let pairs = urls.map { (url: $0, item: makeSortItem($0, basePath: basePath)) }
        return pairs.sorted { compareSortItems($0.item, $1.item) == .orderedAscending }.map(\.url)
    }

    static func sortedRelativePaths(_ paths: [String]) -> [String] {
        let items = paths.map { SortItem(relativePath: $0) }
        guard items.count > 1 else { return items.map(\.relativePath) }
        return items.sorted { compareSortItems($0, $1) == .orderedAscending }.map(\.relativePath)
    }

    static func collectImages(in dir: URL) -> [URL] {
        let basePath = dir.standardizedFileURL.path
        let signature = directorySignature(of: dir)
        if let cached = collectionCache.get(basePath),
           cached.modificationDate == signature.date,
           cached.fileSize == signature.size,
           Date().timeIntervalSince(cached.createdAt) < collectionCacheTTL {
            return cached.urls
        }
        guard let subpaths = try? FileManager.default.subpathsOfDirectory(atPath: basePath),
              !subpaths.isEmpty else {
            collectionCache.set(
                CollectionCacheEntry(urls: [], modificationDate: signature.date, fileSize: signature.size, createdAt: Date()),
                for: basePath
            )
            return []
        }

        var items: [SortItem] = []
        items.reserveCapacity(subpaths.count)
        for rel in subpaths {
            if isJunk(relativePath: rel) { continue }
            guard imageExtensions.contains((rel as NSString).pathExtension.lowercased()) else { continue }
            items.append(SortItem(relativePath: rel))
        }
        guard !items.isEmpty else {
            collectionCache.set(
                CollectionCacheEntry(urls: [], modificationDate: signature.date, fileSize: signature.size, createdAt: Date()),
                for: basePath
            )
            return []
        }
        if items.count > 1 {
            items.sort { compareSortItems($0, $1) == .orderedAscending }
        }
        let urls = items.map { URL(fileURLWithPath: basePath + "/" + $0.relativePath) }
        collectionCache.set(
            CollectionCacheEntry(urls: urls, modificationDate: signature.date, fileSize: signature.size, createdAt: Date()),
            for: basePath
        )
        return urls
    }

    /// 只找排序后的第一张图片（列表封面用），避免把整个图片文件夹完整排序一遍。
    static func firstImage(in dir: URL) -> URL? {
        let basePath = dir.standardizedFileURL.path
        guard let subpaths = try? FileManager.default.subpathsOfDirectory(atPath: basePath),
              !subpaths.isEmpty else { return nil }

        var best: SortItem?
        for rel in subpaths {
            if isJunk(relativePath: rel) { continue }
            guard imageExtensions.contains((rel as NSString).pathExtension.lowercased()) else { continue }
            let item = SortItem(relativePath: rel)
            if let current = best {
                if compareSortItems(item, current) == .orderedAscending {
                    best = item
                }
            } else {
                best = item
            }
        }
        guard let best else { return nil }
        return URL(fileURLWithPath: basePath + "/" + best.relativePath)
    }

    // MARK: - 排序快速路径

    private struct SortItem {
        let relativePath: String
        let hidden: Bool
        let units: [UInt16]

        init(relativePath: String) {
            self.relativePath = relativePath
            self.hidden = MangaFileOrder.isHidden(relativePath: relativePath)
            self.units = Array(relativePath.utf16)
        }
    }

    private static func makeSortItem(_ url: URL, basePath: String) -> SortItem {
        SortItem(relativePath: relativePath(url, basePath: basePath))
    }

    private static func compareSortItems(_ a: SortItem, _ b: SortItem) -> ComparisonResult {
        if a.hidden != b.hidden {
            return a.hidden ? .orderedAscending : .orderedDescending
        }
        return compareNatural(a.relativePath, b.relativePath, a.units, b.units)
    }

    /// 与 `localizedStandardCompare` 结果保持一致：
    /// 只在两个路径完全相同的前缀之后、首次差异是 ASCII 数字时走数值比较快速路径；
    /// 其他情况（包括前导零打平、非数字差异、前缀包含关系）交回系统本地化自然排序。
    private static func compareNatural(
        _ a: String,
        _ b: String,
        _ ua: [UInt16],
        _ ub: [UInt16]
    ) -> ComparisonResult {
        let shared = min(ua.count, ub.count)
        var i = 0
        while i < shared {
            let ca = ua[i]
            let cb = ub[i]
            if ca == cb {
                i += 1
                continue
            }
            if isASCIIDigit(ca), isASCIIDigit(cb) {
                var za = i
                while za < ua.count, ua[za] == 48 { za += 1 }
                var zb = i
                while zb < ub.count, ub[zb] == 48 { zb += 1 }
                var ea = za
                while ea < ua.count, isASCIIDigit(ua[ea]) { ea += 1 }
                var eb = zb
                while eb < ub.count, isASCIIDigit(ub[eb]) { eb += 1 }
                let la = ea - za
                let lb = eb - zb
                if la != lb {
                    return la < lb ? .orderedAscending : .orderedDescending
                }
                for k in 0..<la {
                    if ua[za + k] != ub[zb + k] {
                        return ua[za + k] < ub[zb + k] ? .orderedAscending : .orderedDescending
                    }
                }
                // 数值相同：如果前导零也完全一致，继续比较后面的内容；否则交回系统排序处理。
                if (za - i) == (zb - i) {
                    i = ea
                    continue
                }
            } else if let ordered = asciiAlphanumericOrder(ca, cb) {
                return ordered
            }
            return a.localizedStandardCompare(b)
        }
        if ua.count == ub.count { return .orderedSame }
        return a.localizedStandardCompare(b)
    }

    @inline(__always)
    private static func isASCIIDigit(_ unit: UInt16) -> Bool {
        unit >= 48 && unit <= 57
    }

    /// 常见文件名的 ASCII 字母/数字快速比较：大小写不敏感；数字排在字母前。
    /// 仅当双方都是 ASCII 字母或数字、且忽略大小写后仍不同时返回结果，其余（标点、大小写仅差异等）交回系统排序。
    @inline(__always)
    private static func asciiAlphanumericOrder(_ a: UInt16, _ b: UInt16) -> ComparisonResult? {
        let aDigit = isASCIIDigit(a)
        let bDigit = isASCIIDigit(b)
        let aLetter = (a >= 65 && a <= 90) || (a >= 97 && a <= 122)
        let bLetter = (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
        guard (aDigit || aLetter), (bDigit || bLetter) else { return nil }
        let fa = (a >= 65 && a <= 90) ? a + 32 : a
        let fb = (b >= 65 && b <= 90) ? b + 32 : b
        if fa == fb { return nil }
        return fa < fb ? .orderedAscending : .orderedDescending
    }

    private static func relativePath(_ url: URL, basePath: String) -> String {
        let full = url.path
        if !basePath.isEmpty, full.hasPrefix(basePath) {
            var rel = String(full.dropFirst(basePath.count))
            while rel.hasPrefix("/") { rel.removeFirst() }
            return rel
        }
        let standardized = url.standardizedFileURL.path
        if !basePath.isEmpty, standardized.hasPrefix(basePath) {
            var rel = String(standardized.dropFirst(basePath.count))
            while rel.hasPrefix("/") { rel.removeFirst() }
            return rel
        }
        return standardized
    }
}