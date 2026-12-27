import Foundation
import ImageIO
import UniformTypeIdentifiers

public extension OutputFormat {
    static let jpeg = OutputFormat(id: "image.jpeg", category: .image, type: .jpeg, fileExtension: "jpg")
    static let png = OutputFormat(id: "image.png", category: .image, type: .png, fileExtension: "png")
    static let heic = OutputFormat(id: "image.heic", category: .image, type: .heic, fileExtension: "heic")
    static let tiff = OutputFormat(id: "image.tiff", category: .image, type: .tiff, fileExtension: "tiff")
}

/// Bilder über ImageIO. Aus Dateien mit mehreren Bildern (GIF, TIFF) kommt das erste.
public struct ImageIOConverter: Converter {
    public let supportedInputs: [UTType] = [.heic, .heif, .png, .jpeg, .tiff, .webP, .gif, .bmp]

    public init() {}

    /// Das Format der Quelle fehlt: Es bliebe beim selben Format, das Bild würde nur neu komprimiert.
    public func outputs(for input: UTType) -> [OutputFormat] {
        [.jpeg, .png, .heic, .tiff].filter { !input.conforms(to: $0.type) }
    }

    public func convert(job: ConversionJob, progress: @escaping ProgressHandler) async throws -> URL {
        guard !ImageCompleteness.isTruncated(job.source, type: job.inputType),
              let source = CGImageSourceCreateWithURL(job.source as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              let raw = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              // Bei abgeschnittenen JPGs gibt es trotzdem ein teilweise graues Bild.
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else { throw ConversionError.unreadableSource }
        try Task.checkCancellation()

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let orientation = (properties[kCGImagePropertyOrientation] as? UInt32)
            .flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        var image = try ImageRenderer.oriented(raw, orientation)
        if job.options.convertsToSRGB { image = try ImageRenderer.convertedToSRGB(image) }
        if job.format == .jpeg { image = try ImageRenderer.flattened(image) }
        progress(0.5)
        try Task.checkCancellation()

        var output = ImageMetadata.kept(properties, removingPersonal: job.options.removesMetadata)
        if job.format == .jpeg || job.format == .heic {
            output[kCGImageDestinationLossyCompressionQuality] = min(max(job.options.imageQuality, 0), 1)
        }
        guard let destination = CGImageDestinationCreateWithURL(
            job.destination as CFURL, job.format.type.identifier as CFString, 1, nil)
        else { throw ConversionError.encodingFailed }
        CGImageDestinationAddImage(destination, image, output as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ConversionError.encodingFailed }
        progress(1)
        return job.destination
    }
}

enum ImageMetadata {
    /// Maße, Farbprofil und Ausrichtung der Quelle gelten für das Ergebnis nicht mehr: Die Pixel sind schon aufrecht,
    /// ein Betrachter würde sie sonst ein zweites Mal drehen. Die Druckauflösung verrät nichts und bleibt immer.
    static func kept(_ properties: [CFString: Any], removingPersonal: Bool) -> [CFString: Any] {
        var result: [CFString: Any] = [:]
        for key in [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] { result[key] = properties[key] }
        if removingPersonal { return result }

        for key in [kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary] { result[key] = properties[key] }
        if var exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = nil
            exif[kCGImagePropertyExifPixelYDimension] = nil
            exif[kCGImagePropertyExifColorSpace] = nil
            result[kCGImagePropertyExifDictionary] = exif
        }
        if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = nil
            result[kCGImagePropertyTIFFDictionary] = tiff
        }
        return result
    }
}
