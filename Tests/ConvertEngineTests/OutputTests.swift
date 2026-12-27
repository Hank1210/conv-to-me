@testable import ConvertEngine
import XCTest

final class OutputTests: FolderTestCase {
    func testFileNames() {
        let cases = ["foto.heic": "foto.jpg", "FOTO.HEIC": "FOTO.jpg", "ohne": "ohne.jpg",
                     "Bericht.2024": "Bericht.2024.jpg", "a.b.png": "a.b.jpg", "Über uns.tiff": "Über uns.jpg"]
        for (original, expected) in cases {
            XCTAssertEqual(OutputNaming.fileName(for: original, format: .jpeg), expected)
        }
    }

    func testConflictsAreNumberedAndNothingIsOverwritten() throws {
        let file = try makeFile("quelle.tmp", "neu")
        let target = try makeFile("foto.jpg", "alt")
        XCTAssertEqual(try OutputWriter.save(file, to: target).lastPathComponent, "foto-1.jpg")
        XCTAssertEqual(try OutputWriter.save(file, to: target).lastPathComponent, "foto-2.jpg")
        XCTAssertEqual(try text(target), "alt")
        XCTAssertEqual(try text(folder.appendingPathComponent("foto-1.jpg")), "neu")
    }

    func testDanglingLinkCountsAsTaken() throws {
        let file = try makeFile("quelle.tmp", "neu")
        let link = folder.appendingPathComponent("foto.jpg"), missing = folder.appendingPathComponent("fehlt.jpg")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: missing)
        XCTAssertEqual(try OutputWriter.save(file, to: link).lastPathComponent, "foto-1.jpg")
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
    }

    func testParallelSavesGetDifferentNames() async throws {
        let file = try makeFile("quelle.tmp", "neu"), target = folder.appendingPathComponent("foto.jpg")
        let saved = try await withThrowingTaskGroup(of: URL.self) { group in
            for _ in 0..<20 { group.addTask { try OutputWriter.save(file, to: target) } }
            return try await group.reduce(into: Set<URL>()) { $0.insert($1) }
        }
        XCTAssertEqual(saved.count, 20)
    }

    /// Der Weg für andere Laufwerke, auf denen sich Dateien nicht klonen lassen.
    func testCopyingContentsNeverOverwrites() throws {
        let file = try makeFile("quelle.tmp", "neu"), taken = try makeFile("foto.jpg", "alt")
        XCTAssertThrowsError(try OutputWriter.copyContents(of: file, toNewFile: taken)) {
            XCTAssertEqual(($0 as? POSIXError)?.code, .EEXIST)
        }
        XCTAssertEqual(try text(taken), "alt")
        let free = folder.appendingPathComponent("frei.jpg")
        try OutputWriter.copyContents(of: file, toNewFile: free)
        XCTAssertEqual(try text(free), "neu")
    }

    func testMissingFolderFails() throws {
        let file = try makeFile("quelle.tmp")
        XCTAssertThrowsError(try OutputWriter.save(file, to: folder.appendingPathComponent("fehlt/foto.jpg"))) {
            XCTAssertEqual(($0 as? POSIXError)?.code, .ENOENT)
        }
    }
}
