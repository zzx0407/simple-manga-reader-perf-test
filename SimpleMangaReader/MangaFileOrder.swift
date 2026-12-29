import Foundation

/// 正文阅读和列表封面共用的图片收集/排序规则，避免两处不一致导致“列表有封面、打开却跳过封面”。
enum MangaFileOrder {
    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "webp", "gif", "bmp",
        "tif", "tiff", "heic", "heif", "avif"
    ]

    static func isJunk(relativePath path: String) -> Bool {
        if path.hasPrefix("__MACOSX/") || path.contains("/__MACOSX/") { return true }
        let name = (path as NSString).lastPathComponent
        if name == ".DS_Store" || name.hasPrefix("._") { return true }
        return false
    }

    static func isHidden(relativePath path: String) -> Bool {
        path.split(separator: "/").contains { $0.hasPrefix(".") && $0 != "." && $0 != ".." }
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
        let items = urls.map { makeSortItem($0, basePath: basePath) }
        return items.sorted { compareSortItems($0, $1) == .orderedAscending }.map(\.url)
    }

    static func sortedRelativePaths(_ paths: [String]) -> [String] {
        let items = paths.map {
            SortItem(url: URL(fileURLWithPath: "/"), relativePath: $0)
        }
        return items.sorted { compareSortItems($0, $1) == .orderedAscending }.map(\.relativePath)
    }

    static func collectImages(in dir: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: []
        ) else { return [] }

        let basePath = dir.standardizedFileURL.path
        var items: [SortItem] = []
        for case let fileURL as URL in enumerator {
            let rel = relativePath(fileURL, basePath: basePath)
            if isJunk(relativePath: rel) { continue }
            if imageExtensions.contains(fileURL.pathExtension.lowercased()) {
                items.append(SortItem(url: fileURL, relativePath: rel))
            }
        }
        guard items.count > 1 else { return items.map(\.url) }
        items.sort { compareSortItems($0, $1) == .orderedAscending }
        return items.map(\.url)
    }

    /// 只找排序后的第一张图片（列表封面用），避免把整个图片文件夹完整排序一遍。
    static func firstImage(in dir: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: []
        ) else { return nil }

        let basePath = dir.standardizedFileURL.path
        var best: SortItem?
        for case let fileURL as URL in enumerator {
            let rel = relativePath(fileURL, basePath: basePath)
            if isJunk(relativePath: rel) { continue }
            guard imageExtensions.contains(fileURL.pathExtension.lowercased()) else { continue }
            let item = SortItem(url: fileURL, relativePath: rel)
            if let current = best {
                if compareSortItems(item, current) == .orderedAscending {
                    best = item
                }
            } else {
                best = item
            }
        }
        return best?.url
    }

    // MARK: - 排序快速路径

    private struct SortItem {
        let url: URL
        let relativePath: String
        let hidden: Bool
        let units: [UInt16]

        init(url: URL, relativePath: String) {
            self.url = url
            self.relativePath = relativePath
            self.hidden = MangaFileOrder.isHidden(relativePath: relativePath)
            self.units = Array(relativePath.utf16)
        }
    }

    private static func makeSortItem(_ url: URL, basePath: String) -> SortItem {
        SortItem(url: url, relativePath: relativePath(url, basePath: basePath))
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

    private static func relativePath(_ url: URL, basePath: String) -> String {
        let full = url.standardizedFileURL.path
        if !basePath.isEmpty, full.hasPrefix(basePath) {
            var rel = String(full.dropFirst(basePath.count))
            while rel.hasPrefix("/") { rel.removeFirst() }
            return rel
        }
        return full
    }
}