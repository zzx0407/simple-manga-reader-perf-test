import CoreGraphics

/// 自动识别并裁掉页面四周的纯色空白边（白边、黑边等）。
/// 逐条边独立识别背景色并迭代向内裁剪，支持：
/// - 白边 / 黑边只出现在任意一侧或多侧；
/// - 同一页不同边分别是白边和黑边（例如左白右黑）；
/// - 先裁掉外侧黑框、再裁内侧白边这类多层边框。
enum AutoCrop {
    /// 分析用缩略图的最长边
    private static let analysisMaxSide = 640
    /// 与背景色的单通道最大差值（0–255），用于容忍 JPEG 压缩噪点
    private static let colorTolerance = 24
    /// 一行/列里允许出现的非背景像素比例，用于容忍灰尘点
    private static let noiseFraction = 0.003
    /// 裁剪后在四周保留的安全边距比例
    private static let safetyFraction = 0.006
    /// 一条边被认为是纯色空白边所需的最低占比
    private static let edgeCoverageThreshold = 0.72
    /// 最多迭代裁剪的轮数，避免异常图片反复向内吞噬
    private static let maxTrimPasses = 6
    private static let colorSpace = CGColorSpaceCreateDeviceRGB()

    /// 返回相对于原图像素坐标的裁剪矩形（原点在左上角）；不需要裁剪时返回 nil。
    static func cropRect(for image: CGImage) -> CGRect? {
        let fullWidth = image.width
        let fullHeight = image.height
        guard fullWidth >= 20, fullHeight >= 20 else { return nil }

        let scale = min(1, CGFloat(analysisMaxSide) / CGFloat(max(fullWidth, fullHeight)))
        let width = max(1, Int((CGFloat(fullWidth) * scale).rounded()))
        let height = max(1, Int((CGFloat(fullHeight) * scale).rounded()))
        guard let pixels = analysisPixels(of: image, width: width, height: height) else { return nil }

        return pixels.withUnsafeBufferPointer { raw -> CGRect? in
            guard let base = raw.baseAddress else { return nil }
            // 当前保留区域（分析图像素坐标）
            var left = 0
            var right = width
            var top = 0
            var bottom = height
            var didTrimAny = false

            // 每条边单独找背景色，再把整行/整列空白的部分裁掉；
            // 多跑几轮，让被其他边挡住或分批出现的边（比如外黑框 + 内白边）也能被处理。
            for _ in 0..<maxTrimPasses {
                var didTrimInPass = false

                // 左边缘
                if right - left > 4, bottom - top >= 8 {
                    let start = (top * width + left) * 4
                    if let background = edgeBackgroundColor(
                        base: base,
                        start: start,
                        stride: width * 4,
                        count: bottom - top
                    ) {
                        var count = 0
                        while left + count < right,
                              isBlankColumn(left + count, top: top, bottom: bottom, width: width, base: base, background: background) {
                            count += 1
                        }
                        if count > 0, count < right - left {
                            left += count
                            didTrimInPass = true
                        }
                    }
                }

                // 右边缘
                if right - left > 4, bottom - top >= 8 {
                    let start = (top * width + right - 1) * 4
                    if let background = edgeBackgroundColor(
                        base: base,
                        start: start,
                        stride: width * 4,
                        count: bottom - top
                    ) {
                        var count = 0
                        while count < right - left,
                              isBlankColumn(right - 1 - count, top: top, bottom: bottom, width: width, base: base, background: background) {
                            count += 1
                        }
                        if count > 0, count < right - left {
                            right -= count
                            didTrimInPass = true
                        }
                    }
                }

                // 上边缘（使用左右裁剪后的宽度）
                if bottom - top > 4, right - left >= 8 {
                    let start = (top * width + left) * 4
                    if let background = edgeBackgroundColor(
                        base: base,
                        start: start,
                        stride: 4,
                        count: right - left
                    ) {
                        var count = 0
                        while top + count < bottom,
                              isBlankRow(top + count, left: left, right: right, width: width, base: base, background: background) {
                            count += 1
                        }
                        if count > 0, count < bottom - top {
                            top += count
                            didTrimInPass = true
                        }
                    }
                }

                // 下边缘
                if bottom - top > 4, right - left >= 8 {
                    let start = ((bottom - 1) * width + left) * 4
                    if let background = edgeBackgroundColor(
                        base: base,
                        start: start,
                        stride: 4,
                        count: right - left
                    ) {
                        var count = 0
                        while count < bottom - top,
                              isBlankRow(bottom - 1 - count, left: left, right: right, width: width, base: base, background: background) {
                            count += 1
                        }
                        if count > 0, count < bottom - top {
                            bottom -= count
                            didTrimInPass = true
                        }
                    }
                }

                if didTrimInPass {
                    didTrimAny = true
                } else {
                    break
                }
            }
            guard didTrimAny else { return nil }

            let padX = max(1, Int((CGFloat(width) * safetyFraction).rounded()))
            let padY = max(1, Int((CGFloat(height) * safetyFraction).rounded()))
            let x0 = max(0, left - padX)
            let x1 = min(width, right + padX)
            let y0 = max(0, top - padY)
            let y1 = min(height, bottom + padY)

            let cropWidth = x1 - x0
            let cropHeight = y1 - y0
            guard cropWidth > 0, cropHeight > 0 else { return nil }
            guard cropWidth < width || cropHeight < height else { return nil }

            // 防止误判把整页裁得只剩一小块
            let keptArea = CGFloat(cropWidth * cropHeight) / CGFloat(width * height)
            guard keptArea >= 0.25,
                  CGFloat(cropWidth) / CGFloat(width) >= 0.3,
                  CGFloat(cropHeight) / CGFloat(height) >= 0.3 else { return nil }

            let sx = CGFloat(fullWidth) / CGFloat(width)
            let sy = CGFloat(fullHeight) / CGFloat(height)
            let px0 = max(0, Int((CGFloat(x0) * sx).rounded(.down)))
            let py0 = max(0, Int((CGFloat(y0) * sy).rounded(.down)))
            let px1 = min(fullWidth, Int((CGFloat(x1) * sx).rounded(.up)))
            let py1 = min(fullHeight, Int((CGFloat(y1) * sy).rounded(.up)))
            guard px1 > px0, py1 > py0 else { return nil }
            if px0 == 0 && py0 == 0 && px1 == fullWidth && py1 == fullHeight { return nil }
            return CGRect(x: CGFloat(px0), y: CGFloat(py0), width: CGFloat(px1 - px0), height: CGFloat(py1 - py0))
        }
    }

    // MARK: - 空白边检测

    /// 一整列是否都是指定背景色（允许极少量灰尘点）。
    @inline(__always)
    private static func isBlankColumn(
        _ x: Int,
        top: Int,
        bottom: Int,
        width: Int,
        base: UnsafePointer<UInt8>,
        background: Color
    ) -> Bool {
        let count = bottom - top
        let maxMismatch = max(1, Int(CGFloat(count) * noiseFraction))
        var mismatch = 0
        var i = (top * width + x) * 4
        let stride = width * 4
        for _ in 0..<count {
            if !matches(base[i], base[i + 1], base[i + 2], background) {
                mismatch += 1
                if mismatch > maxMismatch { return false }
            }
            i += stride
        }
        return true
    }

    /// 一整行是否都是指定背景色（允许极少量灰尘点）。
    @inline(__always)
    private static func isBlankRow(
        _ y: Int,
        left: Int,
        right: Int,
        width: Int,
        base: UnsafePointer<UInt8>,
        background: Color
    ) -> Bool {
        let count = right - left
        let maxMismatch = max(1, Int(CGFloat(count) * noiseFraction))
        var mismatch = 0
        var i = (y * width + left) * 4
        for _ in 0..<count {
            if !matches(base[i], base[i + 1], base[i + 2], background) {
                mismatch += 1
                if mismatch > maxMismatch { return false }
            }
            i += 4
        }
        return true
    }

    // MARK: - 像素分析

    private struct Color {
        let r: Int
        let g: Int
        let b: Int
    }

    private static func analysisPixels(of image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let ok = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let context = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        return ok ? pixels : nil
    }

    /// 判断一条边是否是接近纸张白或黑的纯色空白边，是则返回其平均颜色（作为该边的背景色）。
    /// 白边、黑边各自独立判断，不要求某种颜色占满整圈边框。
    private static func edgeBackgroundColor(
        base: UnsafePointer<UInt8>,
        start: Int,
        stride: Int,
        count: Int
    ) -> Color? {
        guard count >= 8 else { return nil }

        func bucketKey(_ p: Int) -> Int {
            (Int(base[p]) >> 4) << 8 | (Int(base[p + 1]) >> 4) << 4 | (Int(base[p + 2]) >> 4)
        }

        var buckets: [Int: Int] = [:]
        buckets.reserveCapacity(min(count, 128))
        var p = start
        for _ in 0..<count {
            buckets[bucketKey(p), default: 0] += 1
            p += stride
        }
        guard let best = buckets.max(by: { $0.value < $1.value }) else { return nil }

        var sumR = 0, sumG = 0, sumB = 0, matchedCount = 0
        p = start
        for _ in 0..<count {
            if bucketKey(p) == best.key {
                sumR += Int(base[p])
                sumG += Int(base[p + 1])
                sumB += Int(base[p + 2])
                matchedCount += 1
            }
            p += stride
        }
        guard matchedCount > 0 else { return nil }
        var color = Color(r: sumR / matchedCount, g: sumG / matchedCount, b: sumB / matchedCount)

        // 用平均色按容差迭代收敛两次，容忍轻微阴影、扫描渐变和 JPEG 噪点
        for _ in 0..<2 {
            var rSum = 0, gSum = 0, bSum = 0, countMatched = 0
            p = start
            for _ in 0..<count {
                let r = Int(base[p]), g = Int(base[p + 1]), b = Int(base[p + 2])
                if max(abs(r - color.r), max(abs(g - color.g), abs(b - color.b))) <= colorTolerance {
                    rSum += r; gSum += g; bSum += b
                    countMatched += 1
                }
                p += stride
            }
            guard countMatched > 0 else { break }
            color = Color(r: rSum / countMatched, g: gSum / countMatched, b: bSum / countMatched)
        }

        var matched = 0
        p = start
        for _ in 0..<count {
            if matches(base[p], base[p + 1], base[p + 2], color) { matched += 1 }
            p += stride
        }
        let coverage = Double(matched) / Double(count)
        guard coverage >= edgeCoverageThreshold else { return nil }
        guard isNeutralPaperOrInk(color) else { return nil }
        return color
    }

    /// 只接受接近纸张白或黑的颜色，避免把满版彩图误判成留白。
    private static func isNeutralPaperOrInk(_ color: Color) -> Bool {
        let high = max(color.r, max(color.g, color.b))
        let low = min(color.r, min(color.g, color.b))
        let average = (color.r + color.g + color.b) / 3
        let neutral = high - low <= 60
        let light = average >= 190
        let dark = average <= 60
        return neutral && (light || dark)
    }

    @inline(__always)
    private static func matches(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ color: Color) -> Bool {
        let dr = abs(Int(r) - color.r)
        let dg = abs(Int(g) - color.g)
        let db = abs(Int(b) - color.b)
        return max(dr, max(dg, db)) <= colorTolerance
    }
}