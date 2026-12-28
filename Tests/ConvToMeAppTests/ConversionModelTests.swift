import AppKit
import ConvertEngine
import UniformTypeIdentifiers
import XCTest
@testable import ConvToMeApp

/// Ohne Sandbox: Ein schreibgeschützter Ordner steht hier für die fehlende Freigabe. Die echte Sandbox prüft
/// Scripts/test-sandbox.sh.
@MainActor
final class ConversionModelTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!
    /// Antworten auf die Frage nach einem Ordner, der Reihe nach; danach „Abbrechen“.
    private var answers: [URL] = []
    private var questions = 0

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ConvAppTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "ConvAppTest-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        addTeardownBlock { [folder] in
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder!.path)
            try? FileManager.default.removeItem(at: folder!)
        }
    }

    private func makeModel() -> ConversionModel {
        ConversionModel(defaults: defaults) { [unowned self] _, _ in
            questions += 1
            return answers.isEmpty ? nil : answers.removeFirst()
        }
    }

    private func imageData(_ type: NSBitmapImageRep.FileType = .png) -> Data {
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8,
                                     samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return image.representation(using: type, properties: [:])!
    }

    private func makeImage(_ name: String = "foto.png") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try imageData().write(to: url)
        return url
    }

    private func makeFolder(_ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func lockFolder() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
    }

    private func names(in url: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
    }

    func testOpenAndConvertNextToOriginal() async throws {
        let model = makeModel()
        await model.open([try makeImage()])
        XCTAssertEqual(model.formats, [.jpeg, .heic, .tiff])
        model.convert(to: .jpeg)
        XCTAssertTrue(model.isConverting)
        await model.finish()
        XCTAssertFalse(model.isConverting)
        XCTAssertTrue(model.showsSaved)
        XCTAssertNil(model.message)
        XCTAssertEqual(questions, 0)
        XCTAssertEqual(try names(in: folder), ["foto.jpg", "foto.png"])
    }

    func testRemembersLastFormatPerInputType() async throws {
        let model = makeModel()
        await model.open([try makeImage()])
        XCTAssertNil(model.preferredFormat)
        model.convert(to: .heic)
        await model.finish()
        XCTAssertEqual(model.preferredFormat, .heic)

        let restarted = makeModel()
        await restarted.open([folder.appendingPathComponent("foto.png")])
        XCTAssertEqual(restarted.preferredFormat, .heic)
        await restarted.open([folder.appendingPathComponent("foto.heic")])
        XCTAssertNil(restarted.preferredFormat)
    }

    func testSettingsSurviveRestart() {
        let settings = AppSettings(defaults: defaults)
        settings.options.imageQuality = 0.5
        settings.location = .fixedFolder
        settings.fixedFolder = folder
        let restarted = AppSettings(defaults: defaults)
        XCTAssertEqual(restarted.options.imageQuality, 0.5)
        XCTAssertEqual(restarted.location, .fixedFolder)
        XCTAssertEqual(restarted.fixedFolder?.path, folder.path)
    }

    func testUnsupportedFileKeepsTheOpenOne() async throws {
        let model = makeModel(), image = try makeImage()
        await model.open([image])
        let archive = folder.appendingPathComponent("archiv.zip")
        try Data("Text".utf8).write(to: archive)
        await model.open([archive])
        XCTAssertNotNil(model.message)
        XCTAssertEqual(model.file?.url, image)
    }

    func testFixedFolder() async throws {
        let model = makeModel(), target = try makeFolder("Ziel")
        model.settings.location = .fixedFolder
        model.settings.fixedFolder = target
        await model.open([try makeImage()])
        model.convert(to: .jpeg)
        await model.finish()
        XCTAssertEqual(try names(in: target), ["foto.jpg"])
        XCTAssertEqual(questions, 0)
    }

    func testMissingAccessAsksOnceAndUsesTheChosenFolder() async throws {
        let model = makeModel(), target = try makeFolder("Ziel")
        await model.open([try makeImage()])
        try lockFolder()
        answers = [target]
        model.convert(to: .jpeg)
        await model.finish()
        XCTAssertEqual(questions, 1)
        XCTAssertEqual(try names(in: target), ["foto.jpg"])
        XCTAssertNil(model.message)
    }

    func testCancellingTheQuestionSavesNothingAndStaysQuiet() async throws {
        let model = makeModel()
        await model.open([try makeImage()])
        try lockFolder()
        model.convert(to: .jpeg)
        await model.finish()
        XCTAssertEqual(questions, 1)
        XCTAssertNil(model.message)
        XCTAssertFalse(model.showsSaved)
        XCTAssertFalse(model.isConverting)
        XCTAssertEqual(try names(in: folder), ["foto.png"])
    }

    /// Bei einem langen Video käme die Frage nach dem Ordner sonst erst nach getaner Arbeit.
    func testAsksForTheFolderBeforeConverting() async throws {
        struct Failing: Converter {
            let supportedInputs: [UTType] = [.png]
            func outputs(for input: UTType) -> [OutputFormat] { [.png] }
            func convert(job: ConversionJob, progress: @escaping ProgressHandler) async throws -> URL { throw ConversionError.encodingFailed }
        }
        let model = ConversionModel(registry: ConverterRegistry([Failing()]), defaults: defaults) { [unowned self] _, _ in
            questions += 1
            return nil
        }
        await model.open([try makeImage()])
        try lockFolder()
        model.convert(to: .png)
        await model.finish()
        XCTAssertEqual(questions, 1)
        XCTAssertNil(model.message, "Die Umwandlung lief schon")
    }

    func testCancelLeavesNoFile() async throws {
        let model = makeModel()
        await model.open([try makeImage()])
        model.convert(to: .jpeg)
        model.cancel()
        await model.finish()
        XCTAssertNil(model.message)
        XCTAssertEqual(try names(in: folder), ["foto.png"])
    }

    func testPastedImageGoesToTheFixedFolder() async throws {
        let model = makeModel(), target = try makeFolder("Ziel")
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setData(imageData(.tiff), forType: .tiff)
        await model.paste(from: pasteboard)
        let source = try XCTUnwrap(model.file)
        XCTAssertTrue(source.isPasted)
        XCTAssertEqual(model.formats, [.jpeg, .png, .heic])

        answers = [target]
        for _ in 0..<2 {
            model.convert(to: .png)
            await model.finish()
        }
        XCTAssertEqual(questions, 1, "Der gewählte Ordner gilt weiter")
        XCTAssertEqual(try names(in: target).count, 2)

        await model.open([try makeImage()])
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.url.path), "Temporäre Kopie bleibt liegen")
    }

    func testTableNextToOriginal() async throws {
        let model = makeModel(), source = folder.appendingPathComponent("preise.csv")
        try Data("Name;Preis\nTee;1,50\n".utf8).write(to: source)
        await model.open([source])
        XCTAssertEqual(model.formats.map(\.name), ["JSON", "MD", "UTF-8", "UTF-16", "Windows-1252", "ISO-8859-1"])
        model.convert(to: .markdown)
        await model.finish()
        XCTAssertNil(model.message)
        XCTAssertEqual(try names(in: folder), ["preise.csv", "preise.md"])
    }

    func testPastedText() async throws {
        let model = makeModel(), target = try makeFolder("Ziel")
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("Hallo", forType: .string)
        await model.paste(from: pasteboard)
        XCTAssertEqual(model.formats.prefix(4), [.pdf, .docx, .rtf, .html])
        answers = [target]
        model.convert(to: .pdf)
        await model.finish()
        XCTAssertNil(model.message)
        XCTAssertEqual(try names(in: target).map { ($0 as NSString).pathExtension }, ["pdf"])
    }

    func testUnknownCharacterIsNamed() async throws {
        let model = makeModel(), source = folder.appendingPathComponent("notiz.txt")
        try Data("5 €".utf8).write(to: source)
        await model.open([source])
        model.convert(to: try XCTUnwrap(model.formats.first { $0.id == "text.latin1" }))
        await model.finish()
        XCTAssertTrue(model.message?.contains("€") == true, model.message ?? "keine Meldung")
        XCTAssertEqual(try names(in: folder), ["notiz.txt"])
    }

    func testPlannedFilesSaySo() async throws {
        let model = makeModel()
        for name in ["film.mkv", "folien.pptx", "archiv.zip"] {
            let url = folder.appendingPathComponent(name)
            try Data("x".utf8).write(to: url)
            await model.open([url])
            XCTAssertEqual(model.message?.contains("2"), name != "archiv.zip", name)
            XCTAssertNil(model.file)
        }
    }

    func testNoticesKeepEveryLicense() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("THIRD_PARTY_NOTICES.md"), encoding: .utf8)
        let text = String(Notices.attributed(source).characters)
        XCTAssertFalse(text.contains("```"))
        XCTAssertTrue(text.contains("swift-cmark (https://github.com/swiftlang/swift-cmark) (cmark-gfm) · 0.9.0"))
        XCTAssertTrue(text.contains("Copyright (c) 2014, John MacFarlane"))
        XCTAssertTrue(text.contains("END OF TERMS AND CONDITIONS"))
    }

    // MARK: Batch

    func testBatchConvertsAllAndSkipsWhatIsAlreadyThere() async throws {
        let model = makeModel(), jpeg = folder.appendingPathComponent("c.jpg")
        try imageData(.jpeg).write(to: jpeg)
        let archive = folder.appendingPathComponent("archiv.zip")
        try Data("Text".utf8).write(to: archive)
        let a = try makeImage("a.png"), b = try makeImage("b.png")
        await model.open([a, b, jpeg, archive, a])
        XCTAssertNil(model.message)
        XCTAssertEqual(model.items.map(\.file.url), [a, b, jpeg])
        XCTAssertEqual(model.unsupportedCount, 1)
        XCTAssertEqual(model.formats, [.jpeg, .png, .heic, .tiff])
        model.convert(to: .jpeg)
        await model.finish()
        XCTAssertEqual(model.items.map(\.status), [.done(folder.appendingPathComponent("a.jpg")),
                                                   .done(folder.appendingPathComponent("b.jpg")), .skipped])
        XCTAssertEqual(model.progress, 1)
        XCTAssertEqual(model.saved.count, 2)
        XCTAssertTrue(model.showsSaved)
        XCTAssertEqual(try names(in: folder), ["a.jpg", "a.png", "archiv.zip", "b.jpg", "b.png", "c.jpg"])
    }

    func testBatchWithoutCommonFormatKeepsTheOpenFile() async throws {
        let model = makeModel(), image = try makeImage(), table = folder.appendingPathComponent("a.csv")
        try Data("a;b\n1;2".utf8).write(to: table)
        await model.open([image])
        await model.open([image, table])
        XCTAssertNotNil(model.message)
        XCTAssertEqual(model.file?.url, image)
    }

    /// Eine kaputte Datei hält die übrigen nicht auf; derselbe Klick holt danach nur sie nach.
    func testBatchContinuesAfterFailureAndRetriesOnlyTheRest() async throws {
        let model = makeModel()
        let files = try ["a.png", "b.png", "c.png"].map { try makeImage($0) }
        await model.open(files)
        let good = try Data(contentsOf: files[1])
        try good.prefix(good.count / 2).write(to: files[1])
        model.convert(to: .jpeg)
        await model.finish()
        XCTAssertNil(model.message, "Im Batch steht der Fehler in der Liste")
        guard case .failed = model.items[1].status else { return XCTFail("\(model.items[1].status)") }
        XCTAssertEqual(try names(in: folder), ["a.jpg", "a.png", "b.png", "c.jpg", "c.png"])

        try good.write(to: files[1])
        model.convert(to: .jpeg)
        await model.finish()
        XCTAssertEqual(model.saved.map(\.lastPathComponent), ["b.jpg"])
        XCTAssertEqual(try names(in: folder), ["a.jpg", "a.png", "b.jpg", "b.png", "c.jpg", "c.png"])

        // Mit anderer Qualität ist es ein neuer Auftrag für alle.
        model.settings.options.imageQuality = 0.4
        model.convert(to: .jpeg)
        await model.finish()
        XCTAssertEqual(model.saved.map(\.lastPathComponent), ["a-1.jpg", "b-1.jpg", "c-1.jpg"])
    }

    func testBatchAsksOncePerFolderAndKeepsCopiesTogether() async throws {
        let model = makeModel(), target = try makeFolder("Ziel")
        await model.open(try ["a.png", "b.png", "c.png"].map { try makeImage($0) })
        try Data().write(to: folder.appendingPathComponent("b.jpg"))
        try lockFolder()
        answers = [target]
        model.convert(to: .jpeg)
        await model.finish()
        XCTAssertEqual(questions, 1)
        XCTAssertEqual(try names(in: target), ["a.jpg", "b.jpg", "c.jpg"])
    }

    func testBatchDecliningTheQuestionConvertsNothing() async throws {
        let model = makeModel(), gif = folder.appendingPathComponent("a.gif")
        try imageData(.gif).write(to: gif)
        // Beide würden zu a.jpg; das zweite braucht eine Freigabe.
        await model.open([gif, try makeImage("a.png")])
        try lockFolder()
        model.convert(to: .jpeg)
        await model.finish()
        XCTAssertEqual(questions, 1)
        XCTAssertNil(model.message)
        XCTAssertEqual(model.items.map(\.status), [.waiting, .waiting])
        XCTAssertEqual(try names(in: folder), ["a.gif", "a.png"])
    }

    func testBatchCancelKeepsFinishedFiles() async throws {
        /// Hält bei der zweiten Datei an, bis abgebrochen wird.
        struct Waiting: Converter {
            let reached: XCTestExpectation
            let supportedInputs: [UTType] = [.png]
            func outputs(for input: UTType) -> [OutputFormat] { [.jpeg] }
            func convert(job: ConversionJob, progress: @escaping ProgressHandler) async throws -> URL {
                if job.source.lastPathComponent == "b.png" {
                    reached.fulfill()
                    try await Task.sleep(for: .seconds(60))
                }
                try Data("x".utf8).write(to: job.destination)
                return job.destination
            }
        }
        let reached = expectation(description: "zweite Datei")
        let model = ConversionModel(registry: ConverterRegistry([Waiting(reached: reached)]), defaults: defaults) { _, _ in nil }
        await model.open(try ["a.png", "b.png", "c.png"].map { try makeImage($0) })
        model.convert(to: .jpeg)
        await fulfillment(of: [reached], timeout: 10)
        XCTAssertEqual(model.finishedCount, 1)
        model.cancel()
        await model.finish()
        XCTAssertEqual(model.items.map(\.status), [.done(folder.appendingPathComponent("a.jpg")), .waiting, .waiting])
        XCTAssertFalse(model.showsSaved)
        XCTAssertNil(model.message)
        XCTAssertEqual(try names(in: folder), ["a.jpg", "a.png", "b.png", "c.png"])
    }

    // MARK: Finder-Dienste

    private func makeServices(_ model: ConversionModel, showWindow: @escaping () -> Void = {},
                              report: @escaping (FinderServices.Outcome) -> Void = { _ in }, becameIdle: @escaping () -> Void = {}) -> FinderServices {
        FinderServices(model: model, showWindow: showWindow, report: { report($0) }, becameIdle: becameIdle)
    }

    private func pasteboard(_ urls: [URL]) -> NSPasteboard {
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        pasteboard.writeObjects(urls.map { $0 as NSURL })
        addTeardownBlock { pasteboard.releaseGlobally() }
        return pasteboard
    }

    func testServiceConvertsWithoutTouchingTheWindow() async throws {
        let model = makeModel(), open = try makeImage("offen.png")
        await model.open([open])
        let idle = expectation(description: "fertig")
        var outcome: FinderServices.Outcome?, shown = false
        let services = makeServices(model, showWindow: { shown = true }, report: { outcome = $0 }, becameIdle: { idle.fulfill() })
        var error: NSString = ""
        services.convertFiles(pasteboard([try makeImage("a.png"), try makeImage("b.png")]), userData: "image.jpeg", error: &error)
        XCTAssertTrue(services.isBusy)
        await fulfillment(of: [idle], timeout: 10)
        XCTAssertFalse(services.isBusy)
        XCTAssertFalse(shown)
        XCTAssertEqual(outcome?.saved.map(\.lastPathComponent), ["a.jpg", "b.jpg"])
        XCTAssertNil(outcome?.problem)
        XCTAssertEqual(model.file?.url, open)
        XCTAssertEqual(try names(in: folder), ["a.jpg", "a.png", "b.jpg", "b.png", "offen.png"])
    }

    func testServiceReportsWhatWentWrong() async throws {
        let services = makeServices(makeModel()), good = try makeImage("a.png"), bad = try makeImage("b.png")
        let data = try Data(contentsOf: bad)
        try data.prefix(data.count / 2).write(to: bad)
        var outcome = await services.convert([good, bad], to: .jpeg)
        XCTAssertEqual(outcome.saved.count, 1)
        XCTAssertTrue(outcome.problem?.contains("b.png") == true)
        outcome = await services.convert([bad], to: .jpeg)
        XCTAssertTrue(outcome.problem?.contains("b.png") == true)
        outcome = await services.convert([outcome.saved.first ?? folder.appendingPathComponent("a.jpg")], to: .jpeg)
        XCTAssertEqual(outcome.saved, [])
        XCTAssertNotNil(outcome.problem, "Schon JPG")
        outcome = await services.convert([good], to: .pdf)
        XCTAssertNotNil(outcome.problem, "Passt nicht")
        XCTAssertEqual(try names(in: folder), ["a.jpg", "a.png", "b.png"])
    }

    func testServiceCancelledAtTheFolderQuestionStaysQuiet() async throws {
        let services = makeServices(makeModel()), image = try makeImage()
        try lockFolder()
        let outcome = await services.convert([image], to: .jpeg)
        XCTAssertEqual(questions, 1)
        XCTAssertEqual(outcome, .init())
    }

    func testStartOverClosesTheFileAndKeepsEverythingOnDisk() async throws {
        let source = try makeImage(), before = try Data(contentsOf: source)
        let model = makeModel()
        XCTAssertFalse(model.canStartOver)
        await model.open([source])
        model.convert(to: .jpeg)
        model.startOver()
        XCTAssertEqual(model.items.count, 1, "Während der Umwandlung bleibt die Datei offen")
        await model.finish()

        model.startOver()
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertTrue(model.formats.isEmpty)
        XCTAssertFalse(model.showsSaved)
        XCTAssertEqual(try Data(contentsOf: source), before)
        XCTAssertEqual(try names(in: folder), ["foto.jpg", "foto.png"])

        await model.open(imageData: imageData())
        let pasted = try XCTUnwrap(model.file?.url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pasted.path))
        model.startOver()
        XCTAssertFalse(FileManager.default.fileExists(atPath: pasted.path), "Die Arbeitskopie der Zwischenablage wird gelöscht")
    }

    /// Nur ein Start für einen Dienst verbirgt das Fenster, nicht der Start nach einem unerwarteten Ende.
    func testRecognizesServiceLaunch() {
        func launch(_ reason: Int?) -> NSAppleEventDescriptor {
            let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication),
                                               targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                               transactionID: AETransactionID(kAnyTransactionID))
            if let reason { event.setParam(.init(enumCode: OSType(reason)), forKeyword: AEKeyword(keyAEPropData)) }
            return event
        }
        XCTAssertTrue(AppDelegate.isServiceLaunch(launch(Int(keyAELaunchedAsServiceItem))))
        XCTAssertFalse(AppDelegate.isServiceLaunch(launch(Int(keyAELaunchedAsLogInItem))))
        XCTAssertFalse(AppDelegate.isServiceLaunch(launch(nil)))
        XCTAssertFalse(AppDelegate.isServiceLaunch(nil))
    }

    /// Jeder Eintrag im Menü muss eine Methode und ein Format haben, das für alle seine Dateitypen geht.
    func testInfoPlistServicesFitTheCode() throws {
        let entries = try XCTUnwrap(infoPlist()["NSServices"] as? [[String: Any]])
        XCTAssertEqual(entries.compactMap { $0["NSUserData"] as? String }, FinderServices.formats.map(\.id))
        for entry in entries {
            let message = try XCTUnwrap(entry["NSMessage"] as? String)
            XCTAssertTrue(FinderServices.instancesRespond(to: Selector("\(message):userData:error:")), message)
            XCTAssertEqual(entry["NSPortName"] as? String, AppIdentity.name)
            let format = FinderServices.formats.first { $0.id == entry["NSUserData"] as? String }
            for type in try XCTUnwrap(entry["NSSendFileTypes"] as? [String]).map({ try XCTUnwrap(UTType($0), $0) }) {
                let formats = AppIdentity.registry.outputs(for: type)
                XCTAssertFalse(formats.isEmpty, type.identifier)
                if let format { XCTAssertTrue(formats.contains(format) || AppIdentity.registry.isAlready(type, in: format), type.identifier) }
            }
        }
    }

    func testRelatedItemOnlyForSameNameWithOtherExtension() {
        let source = URL(fileURLWithPath: "/a/foto.HEIC")
        let possible = { (path: String) in
            RelatedItem.isPossible(source: source, destination: URL(fileURLWithPath: path))
        }
        XCTAssertTrue(possible("/a/foto.jpg"))
        XCTAssertFalse(possible("/a/foto-1.jpg"))
        XCTAssertFalse(possible("/b/foto.jpg"))
        XCTAssertFalse(possible("/a/foto.heic"))
    }

    private func infoPlist() throws -> [String: Any] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Support/ConvToMe-Info.plist"))
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    /// Ohne Anmeldung in der Info.plist fragt die App unnötig nach dem Ordner.
    func testInfoPlistDeclaresEveryOutputExtension() throws {
        let types = try XCTUnwrap(infoPlist()["CFBundleDocumentTypes"] as? [[String: Any]])
        let declared = Set(types.filter { $0["NSIsRelatedItemType"] as? Bool == true }
            .flatMap { $0["CFBundleTypeExtensions"] as? [String] ?? [] })
        let opened = types.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }.compactMap { UTType($0) }
        let needed = Set(opened.flatMap(AppIdentity.registry.outputs).map(\.fileExtension))
        XCTAssertFalse(needed.isEmpty)
        XCTAssertTrue(needed.isSubset(of: declared), "Fehlt: \(needed.subtracting(declared))")
    }
}
