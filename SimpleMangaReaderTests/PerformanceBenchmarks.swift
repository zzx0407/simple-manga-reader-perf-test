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
        var checks: [String: Bool] = [:]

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

        // 同轮运行一份旧版排序逻辑作为对照（v3.2.0 原版实现）
        var legacyCollectedCount = 0
        let collectLegacyMs = try averageMs(iterations: 1) {
            autoreleasepool {
                legacyCollectedCount = legacyCollectImages(in: sortRoot).count
            }
        }
        XCTAssertEqual(legacyCollectedCount, 3000)
        metrics["collect_images_3000_files_legacy"] = collectLegacyMs

        var collectedCount = 0
        let collectMs = try averageMs(iterations: 3) {
            autoreleasepool {
                let urls = MangaFileOrder.collectImages(in: sortRoot)
                collectedCount = urls.count
            }
        }
        XCTAssertEqual(collectedCount, 3000)
        metrics["collect_images_3000_files"] = collectMs

        // 排序结果一致性抽查（自然数字、前导零、隐藏文件、中文名称）
        let sampleNames = [
            "第1话/page-2.jpg", "第1话/page-10.jpg", "第1话/page-02.jpg",
            "第2话/page-1.jpg", "第10话/page-1.jpg", ".cover.jpg",
            "第1话/.hidden.jpg", "第1话/page-1.jpg", "第1话/page-11.jpg",
            "00.jpg", "page-0001.jpg", "page-0002.jpg", "Page-0003.jpg",
            "A.jpg", "a.jpg", "b.jpg", "B.jpg", "第1话/page-1-A.jpg"
        ]
        let expectedSample = legacySortedRelativePaths(sampleNames)
        let actualSample = MangaFileOrder.sortedRelativePaths(sampleNames)
        checks["sort_order_matches_legacy"] = actualSample == expectedSample
        XCTAssertEqual(actualSample, expectedSample)
        if actualSample != expectedSample {
            notes["sort_expected"] = expectedSample.joined(separator: ",")
            notes["sort_actual"] = actualSample.joined(separator: ",")
        }

        // 隐藏封面优先 + 图片文件夹收集结果与原版一致
        let hiddenDir = root.appendingPathComponent("hidden-cover-book", isDirectory: true)
        try fm.createDirectory(at: hiddenDir, withIntermediateDirectories: true)
        for name in ["1.jpg", "2.jpg", "10.jpg", ".cover.jpg", "._junk.jpg"] {
            fm.createFile(atPath: hiddenDir.appendingPathComponent(name).path, contents: dummyData)
        }
        let hiddenCollected = MangaFileOrder.collectImages(in: hiddenDir).map(\.lastPathComponent)
        let hiddenLegacy = legacyCollectImages(in: hiddenDir).map(\.lastPathComponent)
        let hiddenCoverURL = MangaFileOrder.firstImage(in: hiddenDir)?.lastPathComponent
        checks["hidden_cover_first"] = hiddenCollected.first == ".cover.jpg"
            && hiddenCollected == hiddenLegacy
            && hiddenCoverURL == ".cover.jpg"
        XCTAssertEqual(hiddenCollected, hiddenLegacy)
        XCTAssertEqual(hiddenCoverURL, ".cover.jpg")
        if hiddenCollected != hiddenLegacy {
            notes["hidden_expected"] = hiddenLegacy.joined(separator: ",")
            notes["hidden_actual"] = hiddenCollected.joined(separator: ",")
        }

        // 2) 目录扫描：60 个子目录，每个 30 张图 + 1 个子目录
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
        let scanLegacyMs = try averageMs(iterations: 3) {
            autoreleasepool {
                scannedCount = legacyScanFolder(scanRoot)
            }
        }
        XCTAssertEqual(scannedCount, 60)
        metrics["folder_scan_60x30_legacy"] = scanLegacyMs

        var legacyFullCount = 0
        let scanLegacyFullMs = try averageMs(iterations: 3) {
            autoreleasepool {
                legacyFullCount = legacyScanFolderFull(scanRoot)
            }
        }
        XCTAssertEqual(legacyFullCount, 60)
        metrics["folder_scan_60x30_legacy_full"] = scanLegacyFullMs

        var optimizedScanCount = 0
        let scanColdMs = try averageMs(iterations: 3) {
            autoreleasepool {
                optimizedScanCount = MangaFolderScanner.scan(folder: scanRoot, useCache: false).items.count
            }
        }
        XCTAssertEqual(optimizedScanCount, 60)
        metrics["folder_scan_60x30_optimized_cold"] = scanColdMs

        MangaFolderScanner.clearCache()
        let warm = MangaFolderScanner.scan(folder: scanRoot)
        XCTAssertEqual(warm.items.count, 60)
        var scanCachedCount = 0
        let scanCachedMs = try averageMs(iterations: 10) {
            autoreleasepool {
                scanCachedCount = MangaFolderScanner.scan(folder: scanRoot).items.count
            }
        }
        XCTAssertEqual(scanCachedCount, 60)
        metrics["folder_scan_60x30_optimized_cache_hit"] = scanCachedMs

        // 3) 自动裁剪算法：预解码 2400×3600，白边 margin=180（含黑色测试内容）
        let cropImage = try makeTestPage(width: 2400, height: 3600, margin: 180)
        guard let cropCG = cropImage.cgImage else { XCTFail("无法生成裁剪测试图"); return }
        let cropRect = AutoCrop.cropRect(for: cropCG)
        XCTAssertNotNil(cropRect)
        if let cropRect {
            notes["autocrop_rect"] = "\(Int(cropRect.origin.x)),\(Int(cropRect.origin.y)),\(Int(cropRect.size.width)),\(Int(cropRect.size.height))"
            checks["autocrop_reasonable"] = cropRect.width < 2200 && cropRect.height < 3400 && cropRect.width > 1900 && cropRect.height > 3000
        }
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
        PageRenderer.clearCache()
        var plainTimes: [Double] = []
        for index in pageURLs.indices {
            let start = CFAbsoluteTimeGetCurrent()
            let image = PageRenderer.render(source: source, index: index, autoCrop: true, smoothing: false, viewport: viewport)
            plainTimes.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
            XCTAssertNotNil(image)
            if let image { notes["plain_size_\(index)"] = "\(Int(image.size.width))x\(Int(image.size.height))" }
        }
        metrics["page_render_cold_plain_1600x2400"] = plainTimes.reduce(0, +) / Double(plainTimes.count)

        // 冷渲染：平滑（2x 解码 + 裁剪 + Lanczos 5×5）
        var smoothTimes: [Double] = []
        var smoothFirstImageSize: CGSize = .zero
        for index in pageURLs.indices {
            let start = CFAbsoluteTimeGetCurrent()
            let image = PageRenderer.render(source: source, index: index, autoCrop: true, smoothing: true, viewport: viewport)
            smoothTimes.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
            XCTAssertNotNil(image)
            if index == 0 { smoothFirstImageSize = image?.size ?? .zero }
            if let image { notes["smooth_size_\(index)"] = "\(Int(image.size.width))x\(Int(image.size.height))" }
        }
        metrics["page_render_cold_smooth_1600x2400"] = smoothTimes.reduce(0, +) / Double(smoothTimes.count)
        checks["smooth_fits_viewport"] = smoothFirstImageSize.width > 0
            && smoothFirstImageSize.width <= viewport.width + 1
            && smoothFirstImageSize.height <= viewport.height + 1

        // 同一页重复渲染（翻回已看过的页 / 重进当前页；现在应命中页面缓存）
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

        // 颜色通道/方向正确性：左红右蓝，平滑缩放后左仍偏红、右仍偏蓝
        let colorURL = pagesDir.appendingPathComponent("color-split.jpg")
        try makeSplitColorPage(width: 1600, height: 2400).jpegData(compressionQuality: 0.95)!.write(to: colorURL)
        PageRenderer.clearCache()
        let colorRendered = PageRenderer.render(
            source: .images([colorURL]),
            index: 0,
            autoCrop: false,
            smoothing: true,
            viewport: CGSize(width: 1206, height: 2622)
        )
        if let cg = colorRendered?.cgImage {
            let left = sampleRGB(cg, xFraction: 0.1, yFraction: 0.5)
            let right = sampleRGB(cg, xFraction: 0.9, yFraction: 0.5)
            checks["smooth_color_orientation"] = left.r > left.b + 80 && right.b > right.r + 80
            notes["color_left"] = "\(left.r),\(left.g),\(left.b)"
            notes["color_right"] = "\(right.r),\(right.g),\(right.b)"
        } else {
            checks["smooth_color_orientation"] = false
        }

        // 5) 图片文件夹封面：每本 800 个文件，首张是真实 JPEG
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
            let cover = await coverStore.cover(for: folder)
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
            XCTAssertNotNil(cover, "图片文件夹封面生成失败")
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

        // 旧版整包解压 + 目录收集排序
        var legacyZipTimes: [Double] = []
        var legacyZipNames: [String] = []
        for i in 0..<3 {
            let dest = root.appendingPathComponent("zip-out-\(i)", isDirectory: true)
            try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            let start = CFAbsoluteTimeGetCurrent()
            try fm.unzipItem(at: zipURL, to: dest)
            legacyZipTimes.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
            let extracted = MangaFileOrder.collectImages(in: dest)
            XCTAssertEqual(extracted.count, 40)
            if i == 0 { legacyZipNames = extracted.map(\.lastPathComponent) }
        }
        metrics["zip_unzip_40_pages_legacy"] = legacyZipTimes.reduce(0, +) / Double(legacyZipTimes.count)

        // 优化版：只解压图片 + 多线程并行 + 按统一规则排序
        var zipTimes: [Double] = []
        var optimizedZipNames: [String] = []
        for i in 0..<3 {
            let dest = root.appendingPathComponent("zip-fast-\(i)", isDirectory: true)
            try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            let start = CFAbsoluteTimeGetCurrent()
            let urls = try ZipImageExtractor.extractImages(from: zipURL, to: dest)
            zipTimes.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
            XCTAssertEqual(urls.count, 40)
            if i == 0 { optimizedZipNames = urls.map(\.lastPathComponent) }
        }
        metrics["zip_extract_40_pages"] = zipTimes.reduce(0, +) / Double(zipTimes.count)
        checks["zip_order_matches_legacy"] = optimizedZipNames == legacyZipNames
        XCTAssertEqual(optimizedZipNames, legacyZipNames)

        notes["zip_bytes"] = "\((try? fm.attributesOfItem(atPath: zipURL.path)[.size] as? Int) ?? 0)"
        notes["device"] = "\(UIDevice.current.model) / iOS \(UIDevice.current.systemVersion)"
        notes["cpu_count"] = "\(ProcessInfo.processInfo.activeProcessorCount)"
        notes["viewport"] = "1206x2622"

        let payload: [String: Any] = [
            "metrics_ms": metrics,
            "notes": notes,
            "checks": checks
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

    private func makeSplitColorPage(width: Int, height: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: width, height: height)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            UIColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
            UIColor(red: 0.1, green: 0.1, blue: 0.9, alpha: 1).setFill()
            ctx.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        }
    }

    private func sampleRGB(_ image: CGImage, xFraction: CGFloat, yFraction: CGFloat) -> (r: Int, g: Int, b: Int) {
        let x = min(max(0, Int(CGFloat(image.width) * xFraction)), image.width - 1)
        let y = min(max(0, Int(CGFloat(image.height) * yFraction)), image.height - 1)
        guard let crop = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return (0, 0, 0) }
        var pixel = [UInt8](repeating: 0, count: 4)
        let ok = pixel.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: 1,
                    height: 1,
                    bitsPerComponent: 8,
                    bytesPerRow: 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            ctx.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        return ok ? (Int(pixel[0]), Int(pixel[1]), Int(pixel[2])) : (0, 0, 0)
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

    /// v3.2.0 FolderView.load 完整逻辑（含构造列表项与本地化排序），用于同轮对照。
    @MainActor
    private func legacyScanFolderFull(_ folder: URL) -> Int {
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
        var result: [FolderItem] = []
        for child in urls {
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
        result.sort { a, b in
            if a.isDirectory != b.isDirectory {
                return a.isDirectory && !b.isDirectory
            }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return result.count
    }

    /// v3.2.0 原版 collectImages 逻辑，用于同轮对照。
    private func legacyCollectImages(in dir: URL) -> [URL] {
        func relativePath(_ url: URL, basePath: String) -> String {
            let full = url.standardizedFileURL.path
            if !basePath.isEmpty, full.hasPrefix(basePath) {
                var rel = String(full.dropFirst(basePath.count))
                while rel.hasPrefix("/") { rel.removeFirst() }
                return rel
            }
            return full
        }
        func comparePaths(_ a: String, _ b: String) -> ComparisonResult {
            let ah = MangaFileOrder.isHidden(relativePath: a)
            let bh = MangaFileOrder.isHidden(relativePath: b)
            if ah != bh { return ah ? .orderedAscending : .orderedDescending }
            return a.localizedStandardCompare(b)
        }
        guard let enumerator = FileManager.default.enumerator(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: []
        ) else { return [] }
        let basePath = dir.standardizedFileURL.path
        var urls: [URL] = []
        for case let fileURL as URL in enumerator {
            let rel = relativePath(fileURL, basePath: basePath)
            if MangaFileOrder.isJunk(relativePath: rel) { continue }
            if MangaFileOrder.imageExtensions.contains(fileURL.pathExtension.lowercased()) {
                urls.append(fileURL)
            }
        }
        return urls.sorted { lhs, rhs in
            let l = relativePath(lhs, basePath: basePath)
            let r = relativePath(rhs, basePath: basePath)
            return comparePaths(l, r) == .orderedAscending
        }
    }

    private func legacySortedRelativePaths(_ paths: [String]) -> [String] {
        func comparePaths(_ a: String, _ b: String) -> ComparisonResult {
            let ah = MangaFileOrder.isHidden(relativePath: a)
            let bh = MangaFileOrder.isHidden(relativePath: b)
            if ah != bh { return ah ? .orderedAscending : .orderedDescending }
            return a.localizedStandardCompare(b)
        }
        return paths.sorted { comparePaths($0, $1) == .orderedAscending }
    }
}