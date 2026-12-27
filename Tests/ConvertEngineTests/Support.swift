import ConvertEngine
import CryptoKit
import Foundation
import UniformTypeIdentifiers
import XCTest

extension OutputFormat {
    static let jpeg = OutputFormat(id: "image.jpeg", category: .image, type: .jpeg, fileExtension: "jpg")
    static let png = OutputFormat(id: "image.png", category: .image, type: .png, fileExtension: "png")
    static let h264 = OutputFormat(id: "video.mp4.h264", category: .video, type: .mpeg4Movie, fileExtension: "mp4")
    static let hevc = OutputFormat(id: "video.mp4.hevc", category: .video, type: .mpeg4Movie, fileExtension: "mp4")
}

/// Backend für Tests: verhält sich so, wie `action` es vorgibt.
struct DummyConverter: Converter {
    typealias Action = @Sendable (ConversionJob, ProgressHandler) async throws -> URL

    var kind = ConverterKind.system
    var supportedInputs: [UTType] = [.image]
    var formats: [OutputFormat] = [.jpeg]
    var quality = ConversionQuality.standard
    var action: Action = { job, progress in
        try Data("umgewandelt".utf8).write(to: job.destination)
        progress(1)
        return job.destination
    }

    func outputs(for input: UTType) -> [OutputFormat] { formats }
    func quality(for input: UTType, to format: OutputFormat) -> ConversionQuality { quality }
    func convert(job: ConversionJob, progress: @escaping ProgressHandler) async throws -> URL {
        try await action(job, progress)
    }
}

/// Eigener Ordner je Test, mit getrenntem Bereich für Arbeitsdateien.
class FolderTestCase: XCTestCase {
    private(set) var folder: URL!
    private(set) var workRoot: URL!

    override func setUpWithError() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ConvTest-\(UUID().uuidString)")
        folder = root.appendingPathComponent("Dateien", isDirectory: true)
        workRoot = root.appendingPathComponent("Arbeit", isDirectory: true)
        for url in [folder!, workRoot!] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
    }

    func makeFile(_ name: String, _ text: String = "original") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    func text(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

    func names(in url: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
    }

    /// Prüft, dass `body` die Datei nicht verändert, auch wenn es wirft. Für die Tests aller Converter gedacht.
    func assertUnchanged<T>(_ file: URL, _ body: () async throws -> T) async throws -> Result<T, Error> {
        let before = try fingerprint(file)
        let result: Result<T, Error>
        do { result = .success(try await body()) } catch { result = .failure(error) }
        XCTAssertEqual(try fingerprint(file), before, "Das Original wurde verändert")
        return result
    }

    private func fingerprint(_ url: URL) throws -> String {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let hash = SHA256.hash(data: try Data(contentsOf: url))
        return "\(hash) \(attributes[.systemFileNumber]!) \(attributes[.modificationDate]!)"
    }
}
