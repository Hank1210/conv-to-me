import ConvertEngine
import XCTest

final class RunnerTests: FolderTestCase {
    private struct TestError: Error {}

    private func runner(_ converter: DummyConverter = DummyConverter()) -> ConversionRunner {
        ConversionRunner(registry: ConverterRegistry([converter]), workRoot: workRoot)
    }

    private func job(_ source: URL, to format: OutputFormat = .jpeg) -> ConversionJob {
        ConversionJob(source: source, inputType: .png, format: format)
    }

    func testSavesNextToOriginalAndCleansUp() async throws {
        let source = try makeFile("foto.png")
        let saved = try await assertUnchanged(source) { try await self.runner().run(self.job(source)) }.get()
        XCTAssertEqual(saved.lastPathComponent, "foto.jpg")
        XCTAssertEqual(try text(saved), "umgewandelt")
        XCTAssertEqual(try names(in: folder), ["foto.jpg", "foto.png"])
        XCTAssertEqual(try names(in: workRoot), [])
    }

    func testSameExtensionNeverReplacesOriginal() async throws {
        let source = try makeFile("foto.jpg")
        let saved = try await assertUnchanged(source) { try await self.runner().run(self.job(source)) }.get()
        XCTAssertEqual(saved.lastPathComponent, "foto-1.jpg")
    }

    func testFailureLeavesNoFiles() async throws {
        let source = try makeFile("foto.png")
        let failing = DummyConverter { job, _ in
            try Data("halb".utf8).write(to: job.destination)
            throw TestError()
        }
        let result = try await assertUnchanged(source) { try await self.runner(failing).run(self.job(source)) }
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is TestError) }
        XCTAssertEqual(try names(in: folder), ["foto.png"])
        XCTAssertEqual(try names(in: workRoot), [])
    }

    /// Auch ein Backend, das den Abbruch selbst nicht bemerkt, legt danach nichts mehr ab.
    func testCancellationLeavesNoFiles() async throws {
        let source = try makeFile("foto.png")
        let started = expectation(description: "gestartet")
        let slow = DummyConverter { job, _ in
            started.fulfill()
            try? await Task.sleep(for: .seconds(30))
            try Data("fertig".utf8).write(to: job.destination)
            return job.destination
        }
        let result = try await assertUnchanged(source) {
            let runner = self.runner(slow), job = self.job(source)
            let task = Task { try await runner.run(job) }
            await self.fulfillment(of: [started], timeout: 5)
            task.cancel()
            return try await task.value
        }
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try names(in: folder), ["foto.png"])
        XCTAssertEqual(try names(in: workRoot), [])
    }

    func testRejectsBackendThatReturnsTheOriginal() async throws {
        let source = try makeFile("foto.png")
        let wrong = DummyConverter { job, _ in job.source }
        let result = try await assertUnchanged(source) { try await self.runner(wrong).run(self.job(source)) }
        XCTAssertThrowsError(try result.get()) { XCTAssertEqual($0 as? ConversionError, .noOutput) }
    }

    func testUnsupportedCombination() async throws {
        let source = try makeFile("foto.png")
        do {
            _ = try await runner().run(job(source, to: .h264))
            XCTFail("Fehler erwartet")
        } catch {
            XCTAssertEqual(error as? ConversionError, .unsupported(input: "public.png", format: "video.mp4.h264"))
        }
    }

    func testCustomFolderAndCustomSave() async throws {
        let source = try makeFile("foto.png"), other = folder.appendingPathComponent("Ziel", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let custom = ConversionRunner(registry: ConverterRegistry([DummyConverter()]), workRoot: workRoot) { file, target in
            XCTAssertEqual(target.lastPathComponent, "foto.jpg")
            return try OutputWriter.save(file, to: target.deletingLastPathComponent().appendingPathComponent("eigen.jpg"))
        }
        let saved = try await custom.run(ConversionJob(source: source, inputType: .png, format: .jpeg, folder: other))
        XCTAssertEqual(saved.path, other.appendingPathComponent("eigen.jpg").path)
    }
}
