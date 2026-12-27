import CoreGraphics
import CoreImage
import ImageIO

/// Aufrichten, Farbraum und Transparenz. Übernommen aus Pic to me (ImageEngine/ImageProcessor.swift).
enum ImageRenderer {
    // `CIContext` ist teuer in der Erstellung und darf aus mehreren Threads benutzt werden.
    // Ohne Zwischenspeicher, sonst wächst der Speicher bei vielen Bildern.
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    static func oriented(_ image: CGImage, _ orientation: CGImagePropertyOrientation) throws -> CGImage {
        guard orientation != .up else { return image }
        let result = CIImage(cgImage: image).oriented(orientation)
        return try render(result, bounds: result.extent, like: image)
    }

    static func convertedToSRGB(_ image: CGImage) throws -> CGImage {
        if image.colorSpace?.name == CGColorSpace.sRGB { return image }
        return try render(CIImage(cgImage: image), bounds: bounds(image), like: image, colorSpace: sRGB)
    }

    /// Legt das Bild auf Weiß, für Formate ohne Transparenz.
    static func flattened(_ image: CGImage) throws -> CGImage {
        guard hasAlpha(image) else { return image }
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? sRGB
        guard let canvas = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: space,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw ConversionError.encodingFailed }
        canvas.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        canvas.fill(bounds(image))
        canvas.draw(image, in: bounds(image))
        guard let result = canvas.makeImage() else { throw ConversionError.encodingFailed }
        return result
    }

    static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: false
        default: true
        }
    }

    private static func bounds(_ image: CGImage) -> CGRect {
        CGRect(x: 0, y: 0, width: image.width, height: image.height)
    }

    /// Farbprofil und Farbtiefe richten sich nach `original`. Core Image schreibt nur RGB; Graustufen, CMYK und
    /// Bilder mit Farbtabelle werden deshalb zu sRGB.
    private static func render(_ image: CIImage, bounds: CGRect, like original: CGImage,
                               colorSpace: CGColorSpace? = nil) throws -> CGImage {
        let own = original.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
        let format: CIFormat = original.bitsPerComponent > 8 ? .RGBA16 : .RGBA8
        guard let result = context.createCGImage(image, from: bounds, format: format,
                                                 colorSpace: colorSpace ?? own ?? sRGB)
        else { throw ConversionError.encodingFailed }
        // Core Image liefert immer einen Alphakanal. Hatte das Original keinen, ihn als unbenutzt kennzeichnen.
        guard !hasAlpha(original), let provider = result.dataProvider, let space = result.colorSpace else {
            return result
        }
        let info = result.bitmapInfo.subtracting(.alphaInfoMask)
            .union(CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue))
        return CGImage(width: result.width, height: result.height, bitsPerComponent: result.bitsPerComponent,
                       bitsPerPixel: result.bitsPerPixel, bytesPerRow: result.bytesPerRow, space: space,
                       bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: true,
                       intent: result.renderingIntent) ?? result
    }
}
