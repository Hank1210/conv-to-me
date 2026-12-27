import ConvertEngine
import ImageIO
import UniformTypeIdentifiers
import XCTest

final class ImageConverterTests: FolderTestCase {
    private func image(_ name: String, _ type: UTType, _ images: [CGImage] = [TestImages.halves()],
                       _ properties: [CFString: Any] = [:]) -> URL {
        let url = folder.appendingPathComponent(name)
        TestImages.write(images, as: type, to: url, properties: properties)
        return url
    }

    private func convert(_ source: URL, to format: OutputFormat, _ options: ConversionOptions = .init()) async throws -> URL {
        let type = try XCTUnwrap(InputType.detect(source))
        let runner = ConversionRunner(registry: ConverterRegistry([ImageIOConverter()]), workRoot: workRoot)
        let job = ConversionJob(source: source, inputType: type, format: format, options: options)
        return try await assertUnchanged(source) { try await runner.run(job) }.get()
    }

    private func assertClose(_ a: [Int], _ b: [Int], tolerance: Int = 12, line: UInt = #line) {
        XCTAssertTrue(zip(a, b).allSatisfy { abs($0 - $1) <= tolerance }, "\(a) statt \(b)", line: line)
    }

    func testEveryCombination() async throws {
        for (name, input) in [("a.heic", UTType.heic), ("b.png", .png), ("c.jpg", .jpeg), ("d.tiff", .tiff),
                              ("e.gif", .gif), ("f.bmp", .bmp)] {
            let source = image(name, input)
            for format in ImageIOConverter().outputs(for: input) {
                let result = TestImages.read(try await convert(source, to: format))
                XCTAssertEqual(result.type, format.type, "\(name) → \(format.id)")
                XCTAssertEqual([result.image.width, result.image.height], [80, 40])
                assertClose(TestImages.pixel(result.image, x: 10, y: 20), [255, 0, 0, 255])
                assertClose(TestImages.pixel(result.image, x: 70, y: 20), [0, 255, 0, 255])
            }
        }
    }

    func testOffersEveryFormatExceptTheOwn() {
        let ids = { ImageIOConverter().outputs(for: $0).map(\.fileExtension) }
        XCTAssertEqual(ids(.heic), ["jpg", "png", "tiff"])
        XCTAssertEqual(ids(.jpeg), ["png", "heic", "tiff"])
        XCTAssertEqual(ids(.webP), ["jpg", "png", "heic", "tiff"])
    }

    /// macOS schreibt kein WebP; ein fertiges 1×1-Bild (verlustfrei, frei erzeugt) prüft das Lesen.
    func testReadsWebP() async throws {
        let bytes = try XCTUnwrap(Data(base64Encoded: "UklGRhoAAABXRUJQVlA4TA0AAAAvAAAAEAcQERGIiP4HAA=="))
        let source = folder.appendingPathComponent("web.webp")
        try bytes.write(to: source)
        XCTAssertEqual(InputType.detect(source), .webP)
        let result = TestImages.read(try await convert(source, to: .png))
        XCTAssertEqual(result.image.width, 1)
    }

    func testRemovesPersonalMetadataByDefault() async throws {
        let source = image("foto.heic", .heic, [TestImages.halves()], TestImages.cameraProperties())
        XCTAssertNotNil(TestImages.read(source).properties[kCGImagePropertyGPSDictionary], "Testbild ohne Standort")
        for format in [OutputFormat.jpeg, .png, .tiff] {
            let url = try await convert(source, to: format)
            let properties = TestImages.read(url).properties
            XCTAssertNil(properties[kCGImagePropertyGPSDictionary], format.id)
            XCTAssertNil(properties[kCGImagePropertyIPTCDictionary], format.id)
            let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
            XCTAssertNil(tiff?[kCGImagePropertyTIFFModel], format.id)
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
            XCTAssertNil(exif?[kCGImagePropertyExifDateTimeOriginal], format.id)
            XCTAssertNil(try Data(contentsOf: url).range(of: Data("Testkamera".utf8)), format.id)
        }
    }

    func testKeepsMetadataWhenAsked() async throws {
        let source = image("foto.heic", .heic, [TestImages.halves()], TestImages.cameraProperties())
        var options = ConversionOptions()
        options.removesMetadata = false
        let properties = TestImages.read(try await convert(source, to: .jpeg, options)).properties
        XCTAssertNotNil(properties[kCGImagePropertyGPSDictionary])
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertEqual(exif?[kCGImagePropertyExifDateTimeOriginal] as? String, "2026:11:28 10:00:00")
    }

    func testKeepsPrintResolution() async throws {
        let source = image("scan.tiff", .tiff, [TestImages.halves()], [kCGImagePropertyDPIWidth: 300,
                                                                       kCGImagePropertyDPIHeight: 300])
        let properties = TestImages.read(try await convert(source, to: .jpeg)).properties
        XCTAssertEqual(properties[kCGImagePropertyDPIWidth] as? Double ?? 0, 300, accuracy: 1)
    }

    /// Ausrichtung 6: Das Bild liegt gedreht in der Datei. Links wird oben.
    func testTurnsUprightExactlyOnce() async throws {
        let source = image("quer.jpg", .jpeg, [TestImages.halves()], TestImages.cameraProperties(orientation: 6))
        for removes in [true, false] {
            var options = ConversionOptions()
            options.removesMetadata = removes
            let result = TestImages.read(try await convert(source, to: .png, options))
            XCTAssertEqual([result.image.width, result.image.height], [40, 80])
            XCTAssertEqual(result.properties[kCGImagePropertyOrientation] as? Int ?? 1, 1)
            assertClose(TestImages.pixel(result.image, x: 20, y: 5), [255, 0, 0, 255])
            assertClose(TestImages.pixel(result.image, x: 20, y: 75), [0, 255, 0, 255])
        }
    }

    func testTransparencyBecomesWhiteOnlyInJPEG() async throws {
        let source = image("logo.png", .png, [TestImages.transparent()])
        let jpeg = TestImages.read(try await convert(source, to: .jpeg)).image
        assertClose(TestImages.pixel(jpeg, x: 5, y: 5), [255, 255, 255, 255])
        let tiff = TestImages.read(try await convert(source, to: .tiff)).image
        XCTAssertEqual(TestImages.pixel(tiff, x: 5, y: 5)[3], 0)
    }

    func testColorSpaceOption() async throws {
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let source = image("p3.png", .png, [TestImages.halves(space: p3)])
        let converted = TestImages.read(try await convert(source, to: .jpeg))
        XCTAssertTrue((converted.properties[kCGImagePropertyProfileName] as? String ?? "").contains("sRGB"))
        var options = ConversionOptions()
        options.convertsToSRGB = false
        let kept = TestImages.read(try await convert(source, to: .jpeg, options))
        XCTAssertEqual(kept.properties[kCGImagePropertyProfileName] as? String, "Display P3")
    }

    func testGrayscale() async throws {
        let result = TestImages.read(try await convert(image("grau.png", .png, [TestImages.gray()]), to: .jpeg))
        assertClose(TestImages.pixel(result.image, x: 5, y: 5), [255, 255, 255, 255])
    }

    func testAnimatedGIFUsesFirstFrame() async throws {
        let frames = [TestImages.halves(), TestImages.gray()]
        let result = TestImages.read(try await convert(image("film.gif", .gif, frames), to: .png))
        assertClose(TestImages.pixel(result.image, x: 10, y: 20), [255, 0, 0, 255])
    }

    func testQualityChangesFileSize() async throws {
        let source = image("foto.png", .png, [Self.noise()])
        var sizes: [Int] = []
        for quality in [0.2, 0.95] {
            var options = ConversionOptions()
            options.imageQuality = quality
            sizes.append(try Data(contentsOf: try await convert(source, to: .jpeg, options)).count)
        }
        XCTAssertLessThan(sizes[0], sizes[1])
    }

    /// Ohne eigene Prüfung entstünde aus einem abgebrochenen Download ein teilweise leeres Bild.
    func testTruncatedImagesFailWithoutOutput() async throws {
        let runner = ConversionRunner(registry: ConverterRegistry([ImageIOConverter()]), workRoot: workRoot)
        for (type, target) in [(UTType.png, OutputFormat.jpeg), (.jpeg, .png), (.heic, .jpeg), (.tiff, .jpeg),
                               (.gif, .jpeg), (.bmp, .jpeg)] {
            let whole = try Data(contentsOf: image("ganz", type, [Self.noise()]))
            for part in [0.4, 0.85] {
                let source = folder.appendingPathComponent("halb")
                try whole.prefix(Int(Double(whole.count) * part)).write(to: source)
                let result = try await assertUnchanged(source) {
                    try await runner.run(ConversionJob(source: source, inputType: type, format: target))
                }
                XCTAssertThrowsError(try result.get(), "\(type) \(part)") {
                    XCTAssertEqual($0 as? ConversionError, .unreadableSource)
                }
                XCTAssertEqual(try names(in: folder), ["ganz", "halb"])
            }
        }
    }

    func testTypeComesFromContent() throws {
        let png = image("falsch.jpg", .png)
        XCTAssertEqual(InputType.detect(png), .png)
        XCTAssertEqual(InputType.detect(image("ohne-endung", .jpeg)), .jpeg)
        XCTAssertNil(InputType.detect(try makeFile("text.png", "kein Bild")))
        XCTAssertEqual(InputType.detect(try makeFile("notiz.txt")), .plainText)
        XCTAssertNil(InputType.detect(folder))
        XCTAssertNil(InputType.detect(folder.appendingPathComponent("fehlt.png")))
    }

    private static func noise() -> CGImage {
        var generator = SystemRandomNumberGenerator()
        var bytes = (0..<(100 * 100 * 4)).map { _ in UInt8.random(in: 0...255, using: &generator) }
        return CGContext(data: &bytes, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 400,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
    }
}
