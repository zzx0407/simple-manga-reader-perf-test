import UIKit
import Accelerate
import CoreGraphics
import ImageIO

enum PageRenderer {
    private static let colorSpace = CGColorSpaceCreateDeviceRGB()
    /// 已渲染页面缓存：翻回看过的页、旋转/切模式后回到同一页、封面与正文重复渲染时直接复用。
    /// 使用 NSCache，系统内存吃紧时会自动回收；上限约 128 MB。
    private static let imageCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 32
        cache.totalCostLimit = 128 * 1024 * 1024
        return cache
    }()

    /// 把一页渲染成适合屏幕显示的 UIImage。`viewport` 是屏幕像素尺寸。
    static func render(source: PageSource, index: Int, autoCrop: Bool, smoothing: Bool, viewport: CGSize) -> UIImage? {
        guard viewport.width > 0, viewport.height > 0 else { return nil }
        let cacheKey = makeCacheKey(
            source: source,
            index: index,
            autoCrop: autoCrop,
            smoothing: smoothing,
            viewport: viewport
        )
        if let cacheKey, let cached = imageCache.object(forKey: cacheKey) {
            return cached
        }

        let rendered: UIImage?
        switch source {
        case .images(let urls):
            guard index >= 0, index < urls.count else { return nil }
            rendered = loadImage(url: urls[index], autoCrop: autoCrop, smoothing: smoothing, viewport: viewport)
        case .pdf(let handle):
            rendered = renderPDFPage(handle: handle, index: index, autoCrop: autoCrop, smoothing: smoothing, viewport: viewport)
        }

        if let rendered, let cacheKey {
            let cost = rendered.cgImage.map { $0.bytesPerRow * $0.height } ?? 1
            imageCache.setObject(rendered, forKey: cacheKey, cost: max(cost, 1))
        }
        return rendered
    }

    static func clearCache() {
        imageCache.removeAllObjects()
    }

    private static func makeCacheKey(
        source: PageSource,
        index: Int,
        autoCrop: Bool,
        smoothing: Bool,
        viewport: CGSize
    ) -> NSString? {
        let sizeKey = "\(Int(viewport.width.rounded()))x\(Int(viewport.height.rounded()))"
        let flags = "\(autoCrop ? 1 : 0)\(smoothing ? 1 : 0)"
        switch source {
        case .images(let urls):
            guard index >= 0, index < urls.count else { return nil }
            return "img|\(urls[index].standardizedFileURL.path)|\(index)|\(flags)|\(sizeKey)" as NSString
        case .pdf(let handle):
            return "pdf|\(handle.cacheKey)|\(handle.pageOffset)|\(index)|\(flags)|\(sizeKey)" as NSString
        }
    }

    // MARK: - 图片文件

    private static func loadImage(url: URL, autoCrop: Bool, smoothing: Bool, viewport: CGSize) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let maxSide = max(1, max(viewport.width, viewport.height))
        // 平滑开启时按最终显示尺寸的 2 倍解码，再用 Lanczos 缩到刚好铺满屏幕的尺寸；
        // 关闭时交给 ImageIO 直接缩到屏幕尺寸。
        let decodeLimit: Int
        if smoothing {
            decodeLimit = smoothingDecodeLimit(source: source, viewport: viewport)
        } else {
            decodeLimit = max(1, Int(maxSide))
        }
        guard var cgImage = decodeThumbnail(source: source, maxPixel: decodeLimit) else { return nil }

        if autoCrop, let cropRect = AutoCrop.cropRect(for: cgImage), let cropped = cgImage.cropping(to: cropRect) {
            cgImage = cropped
        }

        if smoothing, let scaled = lanczosScaled(cgImage, maxPixel: fitMaxPixel(for: cgImage, in: viewport)) {
            cgImage = scaled
        }
        return UIImage(cgImage: cgImage)
    }

    /// 读取原图尺寸，算出最终显示最长边，再按 2 倍取解码上限，避免超大原图整张解码后才缩小。
    private static func smoothingDecodeLimit(source: CGImageSource, viewport: CGSize) -> Int {
        let maxSide = max(1, max(viewport.width, viewport.height))
        var decodeLimit = Int(min(maxSide * 2, 6000))
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let rawWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let rawHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              rawWidth > 0, rawHeight > 0 else {
            return max(1, decodeLimit)
        }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let swapped = (5...8).contains(orientation)
        let width = CGFloat(swapped ? rawHeight : rawWidth)
        let height = CGFloat(swapped ? rawWidth : rawHeight)
        let fitScale = min(viewport.width / width, viewport.height / height, 1)
        let targetLongest = max(width, height) * fitScale
        decodeLimit = Int(min(max(targetLongest * 2, 1), 6000).rounded(.up))
        return max(1, decodeLimit)
    }

    private static func decodeThumbnail(source: CGImageSource, maxPixel: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    // MARK: - PDF

    private static func renderPDFPage(handle: PDFDocumentHandle, index: Int, autoCrop: Bool, smoothing: Bool, viewport: CGSize) -> UIImage? {
        // CGPDFDocument 的页码从 1 开始
        guard let page = handle.document.page(at: index + 1 + handle.pageOffset) else { return nil }

        var boxType: CGPDFBox = .cropBox
        var box = page.getBoxRect(.cropBox)
        if box.width <= 1 || box.height <= 1 {
            boxType = .mediaBox
            box = page.getBoxRect(.mediaBox)
        }
        guard box.width > 1, box.height > 1 else { return nil }

        let rotation = ((page.rotationAngle % 360) + 360) % 360
        let sideways = rotation == 90 || rotation == 270
        let displaySize = sideways ? CGSize(width: box.height, height: box.width) : box.size
        guard displaySize.width > 0, displaySize.height > 0 else { return nil }

        let viewWidth = max(1, viewport.width)
        let viewHeight = max(1, viewport.height)
        let fitScale = min(viewWidth / displaySize.width, viewHeight / displaySize.height)
        // 矢量页面按屏幕分辨率渲染；平滑开启时先按 2 倍分辨率渲染再 Lanczos 缩小
        let renderScale = max(fitScale * (smoothing ? 2 : 1), 0.01)
        let pixelWidth = max(1, Int((displaySize.width * renderScale).rounded()))
        let pixelHeight = max(1, Int((displaySize.height * renderScale).rounded()))

        guard let context = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let canvas = CGRect(x: 0, y: 0, width: CGFloat(pixelWidth), height: CGFloat(pixelHeight))
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(canvas)
        context.interpolationQuality = .high

        let transform = page.getDrawingTransform(boxType, rect: canvas, rotate: 0, preserveAspectRatio: true)
        context.concatenate(transform)
        context.drawPDFPage(page)

        guard var cgImage = context.makeImage() else { return nil }

        if autoCrop, let cropRect = AutoCrop.cropRect(for: cgImage), let cropped = cgImage.cropping(to: cropRect) {
            cgImage = cropped
        }
        if smoothing, let scaled = lanczosScaled(cgImage, maxPixel: fitMaxPixel(for: cgImage, in: viewport)) {
            cgImage = scaled
        }
        return UIImage(cgImage: cgImage)
    }

    /// 图片按 scaledToFit 铺进屏幕后，最长边对应的像素数。
    private static func fitMaxPixel(for image: CGImage, in viewport: CGSize) -> CGFloat {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let longest = max(width, height)
        guard longest > 0, viewport.width > 0, viewport.height > 0 else { return longest }
        let scale = min(viewport.width / width, viewport.height / height, 1)
        return longest * scale
    }

    // MARK: - Lanczos 重采样（vImage 高质量 Lanczos 5×5）

    private static func vImageFormat() -> vImage_CGImageFormat {
        vImage_CGImageFormat(
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            colorSpace: Unmanaged.passUnretained(colorSpace),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            version: 0,
            decode: nil,
            renderingIntent: .defaultIntent
        )
    }

    private static func lanczosScaled(_ image: CGImage, maxPixel: CGFloat) -> CGImage? {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let longest = max(width, height)
        guard maxPixel > 0, longest > maxPixel else { return image }

        let scale = maxPixel / longest
        let dstWidth = max(1, Int((width * scale).rounded()))
        let dstHeight = max(1, Int((height * scale).rounded()))
        guard dstWidth != image.width || dstHeight != image.height else { return image }

        var format = vImageFormat()
        var sourceBuffer = vImage_Buffer()
        guard vImageBuffer_InitWithCGImage(
            &sourceBuffer,
            &format,
            nil,
            image,
            vImage_Flags(kvImageNoFlags)
        ) == kvImageNoError else { return nil }
        defer { free(sourceBuffer.data) }

        var destinationBuffer = vImage_Buffer()
        guard vImageBuffer_Init(
            &destinationBuffer,
            vImagePixelCount(dstHeight),
            vImagePixelCount(dstWidth),
            32,
            vImage_Flags(kvImageNoFlags)
        ) == kvImageNoError else { return nil }
        defer { free(destinationBuffer.data) }

        let error = vImageScale_ARGB8888(
            &sourceBuffer,
            &destinationBuffer,
            nil,
            vImage_Flags(kvImageHighQualityResampling)
        )
        guard error == kvImageNoError else { return nil }

        let byteCount = destinationBuffer.rowBytes * dstHeight
        let data = Data(bytes: destinationBuffer.data, count: byteCount)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: dstWidth,
            height: dstHeight,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: destinationBuffer.rowBytes,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}