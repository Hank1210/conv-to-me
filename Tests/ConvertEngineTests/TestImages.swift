@testable import ConvertEngine
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Erzeugte Testbilder; im Repo liegen keine Bilddateien.
enum TestImages {
    static let red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    static let green = CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)

    /// Linke Hälfte rot, rechte grün.
    static func halves(width: Int = 80, height: Int = 40, space: CGColorSpace = ImageRenderer.sRGB) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(green)
        context.fill(CGRect(x: width / 2, y: 0, width: width / 2, height: height))
        return context.makeImage()!
    }

    static func transparent() -> CGImage {
        CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: ImageRenderer.sRGB,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
    }

    static func gray() -> CGImage {
        let context = CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!,
                                bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        return context.makeImage()!
    }

    static func write(_ images: [CGImage], as type: UTType, to url: URL, properties: [CFString: Any] = [:]) {
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, images.count, nil)!
        for image in images { CGImageDestinationAddImage(destination, image, properties as CFDictionary) }
        precondition(CGImageDestinationFinalize(destination))
    }

    /// Metadaten wie von einer Kamera, mit Standort.
    static func cameraProperties(orientation: Int = 1) -> [CFString: Any] {
        [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyDPIWidth: 300, kCGImagePropertyDPIHeight: 300,
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 19.88, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 102.13, kCGImagePropertyGPSLongitudeRef: "E",
            ] as [CFString: Any],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:11:28 10:00:00"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Testkamera"],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCity: "Teststadt"],
        ]
    }

    static func read(_ url: URL) -> (image: CGImage, type: UTType, properties: [CFString: Any]) {
        let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
        return (CGImageSourceCreateImageAtIndex(source, 0, nil)!, UTType(CGImageSourceGetType(source)! as String)!,
                CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:])
    }

    /// RGBA in sRGB, Ursprung oben links.
    static func pixel(_ image: CGImage, x: Int, y: Int) -> [Int] {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: ImageRenderer.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return bytes.map(Int.init)
    }
}
