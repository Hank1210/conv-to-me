import ConvertEngine
import UniformTypeIdentifiers
import XCTest

final class RegistryTests: XCTestCase {
    func testEmptyRegistryOffersNothing() {
        let registry = ConverterRegistry()
        XCTAssertEqual(registry.outputs(for: .png), [])
        XCTAssertNil(registry.converter(for: .png, to: .jpeg))
        XCTAssertEqual(registry.outputs(forAll: []), [])
    }

    func testMatchesSubtypesButNotOtherTypes() {
        let registry = ConverterRegistry([DummyConverter(supportedInputs: [.image], formats: [.jpeg, .png])])
        XCTAssertEqual(registry.outputs(for: .heic), [.jpeg, .png])
        XCTAssertEqual(registry.outputs(for: .plainText), [])
    }

    func testFormatsAppearOnceInOrderOfRegistration() {
        let registry = ConverterRegistry([DummyConverter(formats: [.png, .jpeg]), DummyConverter(formats: [.jpeg, .h264])])
        XCTAssertEqual(registry.outputs(for: .png).map(\.id), ["image.png", "image.jpeg", "video.mp4.h264"])
    }

    func testFormatsWithSameExtensionStayDistinct() {
        let registry = ConverterRegistry([DummyConverter(supportedInputs: [.movie], formats: [.h264, .hevc])])
        XCTAssertEqual(registry.outputs(for: .quickTimeMovie), [.h264, .hevc])
    }

    func testBatchOffersFormatsThatFitEveryFile() {
        let registry = ConverterRegistry([
            DummyConverter(supportedInputs: [.png], formats: [.jpeg, .h264]),
            DummyConverter(supportedInputs: [.heic], formats: [.png, .jpeg]),
        ])
        // PNG ist für die PNG-Datei schon erreicht, H.264 geht für HEIC nicht.
        XCTAssertEqual(registry.outputs(forAll: [.png, .heic, .png]), [.png, .jpeg])
        XCTAssertTrue(registry.isAlready(.png, in: .png))
        XCTAssertFalse(registry.isAlready(.heic, in: .png))
        XCTAssertEqual(registry.outputs(forAll: [.png, .plainText]), [])
    }

    /// Ohne Programm im Ordner `Helpers` gibt es das Backend nicht.
    func testHelperConvertersNeedTheirProgram() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Helpers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertNil(FFmpegConverter(in: folder))
        XCTAssertNil(MarkItDownConverter(in: folder))
        for name in [FFmpegConverter.helperName, MarkItDownConverter.helperName] {
            let url = folder.appendingPathComponent(name)
            try Data().write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        let ffmpeg = try XCTUnwrap(FFmpegConverter(in: folder)), markItDown = try XCTUnwrap(MarkItDownConverter(in: folder))
        let system = ConverterRegistry([AVFoundationConverter()])
        var full = system
        full.register(ffmpeg)
        full.register(markItDown)
        XCTAssertEqual(full.converter(for: .quickTimeMovie, to: .h264)?.kind, .system)
        XCTAssertEqual(full.converter(for: .quickTimeMovie, to: .gif)?.kind, .optional)
        XCTAssertEqual(full.outputs(for: .pdf), [.markdown])
        XCTAssertEqual(PlannedFormats.outputs(for: .quickTimeMovie, missingIn: system), [.mp3, .gif, .webm, .mkv])
        XCTAssertEqual(PlannedFormats.outputs(for: .mp3, missingIn: system), [])
        XCTAssertEqual(PlannedFormats.outputs(for: .png, missingIn: system), [])
        XCTAssertEqual(PlannedFormats.outputs(for: .quickTimeMovie, missingIn: full), [], "Der Hinweis verschwindet")
    }

    func testSystemWinsOverOptionalRegardlessOfOrder() {
        let system = DummyConverter(kind: .system), optional = DummyConverter(kind: .optional)
        for list in [[system, optional], [optional, system]] {
            XCTAssertEqual(ConverterRegistry(list).converter(for: .png, to: .jpeg)?.kind, .system)
        }
    }

    func testBetterQualityWinsOverSystem() {
        let system = DummyConverter(kind: .system), better = DummyConverter(kind: .optional, quality: .enhanced)
        for list in [[system, better], [better, system]] {
            XCTAssertEqual(ConverterRegistry(list).converter(for: .png, to: .jpeg)?.kind, .optional)
        }
    }

    /// Akzeptanzkriterium 8: Ein Backend dockt an, ohne dass sich sonst etwas ändert.
    func testOptionalBackendAddsNewFormats() {
        let matroska = UTType(importedAs: "org.matroska.mkv")
        var registry = ConverterRegistry([DummyConverter()])
        XCTAssertEqual(registry.outputs(for: matroska), [])
        registry.register(DummyConverter(kind: .optional, supportedInputs: [matroska], formats: [.h264]))
        XCTAssertEqual(registry.outputs(for: matroska), [.h264])
        XCTAssertEqual(registry.converter(for: matroska, to: .h264)?.kind, .optional)
    }
}
