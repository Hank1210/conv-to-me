import AppKit
import ConvertEngine
import SwiftUI
import XCTest
@testable import ConvToMeApp

/// Das neue Fenster-Gerüst: Schalter, Sprache, gemerkte Bereiche und Vorschaubilder.
@MainActor
final class DesignTests: XCTestCase {
    private let suite = "ConvToMeDesignTests"
    private var defaults: UserDefaults!
    private var folder: URL!
    private var before = AppLanguage.en

    override func setUp() async throws {
        before = Localization.current
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ConvDesignTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        Localization.current = before
        try FileManager.default.removeItem(at: folder)
    }

    func testNewDesignIsOffByDefault() {
        let shell = ToMeShellState(defaults: defaults)
        XCTAssertFalse(shell.usesNewDesign)
        XCTAssertTrue(shell.showsSidebar)
        XCTAssertTrue(shell.showsInspector)
    }

    func testLaunchArgumentSwitchesDesign() {
        // Startparameter kommen als Text an.
        defaults.set("YES", forKey: "toMeNewDesign")
        XCTAssertTrue(ToMeShellState(defaults: defaults).usesNewDesign)
        defaults.set("NO", forKey: "toMeNewDesign")
        XCTAssertFalse(ToMeShellState(defaults: defaults).usesNewDesign)
    }

    func testRemembersChoices() {
        let shell = ToMeShellState(defaults: defaults)
        shell.usesNewDesign = true
        shell.showsSidebar = false
        shell.showsInspector = false
        let next = ToMeShellState(defaults: defaults)
        XCTAssertTrue(next.usesNewDesign)
        XCTAssertFalse(next.showsSidebar)
        XCTAssertFalse(next.showsInspector)
    }

    func testOtherLanguagesUseEnglish() {
        XCTAssertEqual(AppLanguage.preferred(["de-AT", "en"]), .de)
        XCTAssertEqual(AppLanguage.preferred(["en-GB", "de"]), .en)
        XCTAssertEqual(AppLanguage.preferred(["fr-FR", "de"]), .en)
        XCTAssertEqual(AppLanguage.preferred([]), .en)
    }

    func testLanguageAppliesAtOnceAndAfterRestart() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertNil(settings.language)
        for language in AppLanguage.allCases {
            settings.language = language
            XCTAssertEqual(loc("de", "en"), language.rawValue)
            Localization.current = language == .en ? .de : .en
            XCTAssertEqual(AppSettings(defaults: defaults).language, language)
            XCTAssertEqual(Localization.current, language)
            XCTAssertEqual(defaults.stringArray(forKey: "AppleLanguages"), [language.rawValue])
        }
        settings.language = nil
        XCTAssertNil(AppSettings(defaults: defaults).language)
        XCTAssertNil(defaults.persistentDomain(forName: suite)?["AppleLanguages"])
    }

    /// Schreibt das Fenster nach build/design-preview: hell und dunkel, Deutsch und Englisch, leer und mit Datei.
    func testRendersPreviews() async throws {
        let size = CGSize(width: 1280, height: 800)
        for language in AppLanguage.allCases {
            for hasFile in [false, true] {
                let model = try await makeModel(language, files: hasFile ? 1 : 0)
                for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                    let file = "\(language.rawValue)-\(name)-\(hasFile ? "file" : "empty")"
                    let picture = try render(MainView(model: model, shell: makeShell()), appearance, size)
                    XCTAssertEqual(picture.size, size, file)
                    try save(picture, file)
                }
            }
        }
    }

    /// Die Mindestgröße muss für alle Spalten reichen; sonst macht macOS das Fenster von sich aus größer.
    func testSmallestWindow() async throws {
        for files in [0, 1, 12] {
            let model = try await makeModel(.de, files: files)
            let picture = try render(MainView(model: model, shell: makeShell()), .aqua, DesignView.minimumSize) { window in
                // Ohne Titel- und Symbolleiste, wie bei der bisherigen Oberfläche.
                XCTAssertEqual(window.contentLayoutRect.size, DesignView.minimumSize)
            }
            try save(picture, "smallest-\(files)")
        }
    }

    /// Im kleinsten Fenster darf nichts ins Überlaufmenü rutschen, auch beim längsten Format und einem langen Dateinamen.
    func testToolbarFitsSmallestWindow() async throws {
        let file = folder.appendingPathComponent("Ein sehr langer Dateiname von der Reise ans Meer im letzten Sommer.mov")
        try Data([0, 0, 0, 20] + Array("ftypqt  ".utf8) + [0, 0, 0, 0] + Array("qt  ".utf8)).write(to: file)
        for language in AppLanguage.allCases {
            for showsInspector in [false, true] {
                let model = try await makeModel(language, files: 0)
                await model.open([file])
                XCTAssertEqual(model.mainFormat, .h264)
                let shell = makeShell()
                shell.showsInspector = showsInspector
                let name = "\(language.rawValue)-toolbar-\(showsInspector ? "inspector" : "plain")"
                let picture = try render(MainView(model: model, shell: shell), .aqua, DesignView.minimumSize) { window in
                    let toolbar = try XCTUnwrap(window.toolbar)
                    XCTAssertTrue(toolbar.allowsUserCustomization)
                    let ids = toolbar.items.map(\.itemIdentifier.rawValue)
                    for id in ["startOver", "open", "showInFinder", "inspector", "main"] { XCTAssertTrue(ids.contains(id), "\(id) fehlt in \(ids)") }
                    let hidden = toolbar.items.filter { $0.view != nil && toolbar.visibleItems?.contains($0) != true }
                    XCTAssertEqual(hidden.map(\.label), [], name)
                    XCTAssertEqual(window.title, file.lastPathComponent)
                    XCTAssertEqual(window.subtitle, model.kindAndSize)
                }
                try save(picture, name)
            }
        }
    }

    /// ↩ wandelt in das erste Format um und danach in das zuletzt benutzte.
    func testReturnConvertsToTheLastFormat() async throws {
        let model = try await makeModel(.de, files: 1)
        XCTAssertEqual(model.mainFormat, .jpeg)
        _ = try render(MainView(model: model, shell: makeShell()), .aqua, DesignView.defaultSize) { window in
            let number = window.windowNumber
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: number,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            let isHandled = window.performKeyEquivalent(with: event)
            XCTAssertTrue(isHandled)
            XCTAssertTrue(model.isConverting)
        }
        await model.finish()
        XCTAssertEqual(model.saved.map(\.lastPathComponent), ["Urlaub am Meer 1.jpg"])
        model.convert(to: .tiff)
        await model.finish()
        XCTAssertEqual(model.mainFormat, .tiff)
    }

    /// Sprache und Design wechseln im offenen Fenster; die Toolbar wird dabei neu aufgebaut.
    func testSwitchingWhileTheWindowIsOpen() async throws {
        let model = try await makeModel(.de, files: 1)
        let shell = makeShell()
        _ = try render(MainView(model: model, shell: shell), .aqua, DesignView.defaultSize) { window in
            for step in 0..<3 {
                for language in AppLanguage.allCases {
                    model.settings.language = language
                    settle(0.2)
                }
                shell.usesNewDesign = false
                settle(0.2)
                XCTAssertNil(Self.splitView(in: window.contentView), "Runde \(step)")
                shell.usesNewDesign = true
                settle(0.3)
                XCTAssertNotNil(Self.splitView(in: window.contentView), "Runde \(step)")
                XCTAssertEqual(window.title, model.title)
            }
        }
    }

    /// Schalter aus: die bisherige Oberfläche, zum Vergleich.
    func testRendersOldInterface() async throws {
        for files in [0, 1, 12] {
            let model = try await makeModel(.de, files: files), shell = makeShell()
            shell.usesNewDesign = false
            try save(try render(MainView(model: model, shell: shell), .aqua, CGSize(width: 520, height: 520)), "old-\(files)")
        }
    }

    func testRendersSettings() throws {
        for language in AppLanguage.allCases {
            let settings = AppSettings(defaults: defaults)
            settings.language = language
            let view = SettingsView(model: ConversionModel(defaults: defaults), settings: settings, shell: makeShell())
            try save(try render(view, .aqua, CGSize(width: 480, height: 672)), "\(language.rawValue)-settings")
        }
    }

    // MARK: Hilfen

    /// Jedes Testfenster braucht eine eigene Toolbar-Kennung, siehe `toolbarID`.
    private func makeShell() -> ToMeShellState {
        let shell = ToMeShellState(defaults: UserDefaults(suiteName: suite)!)
        shell.usesNewDesign = true
        shell.toolbarID = UUID().uuidString
        return shell
    }

    private func makeModel(_ language: AppLanguage, files: Int) async throws -> ConversionModel {
        let model = ConversionModel(defaults: defaults) { _, _ in nil }
        model.settings.language = language
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 60, pixelsHigh: 40, bitsPerSample: 8,
                                     samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
        let urls = try (0..<files).map { number in
            let url = folder.appendingPathComponent("Urlaub am Meer \(number + 1).png")
            try data.write(to: url)
            return url
        }
        await model.open(urls)
        XCTAssertEqual(model.items.count, files)
        return model
    }

    private static func splitView(in view: NSView?) -> NSSplitView? {
        guard let view else { return nil }
        return view as? NSSplitView ?? view.subviews.lazy.compactMap { splitView(in: $0) }.first
    }

    private func settle(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func save(_ picture: NSBitmapImageRep, _ name: String) throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../build.noindex/design-preview", isDirectory: true).standardizedFileURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try XCTUnwrap(picture.representation(using: .png, properties: [:]))
            .write(to: folder.appendingPathComponent("\(name).png"))
    }

    /// Zeichnet in ein Fenster, das nie erscheint: `ImageRenderer` kann Seitenleiste, Inspektor und Toolbar nicht abbilden.
    private func render(_ view: some View, _ appearance: NSAppearance.Name, _ size: CGSize,
                        check: (NSWindow) throws -> Void = { _ in }) throws -> NSBitmapImageRep {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentViewController = NSHostingController(rootView: view)
        window.setFrame(CGRect(origin: .zero, size: size), display: false)
        defer { window.close() }
        // SwiftUI baut Toolbar und Spalten erst in den nächsten Durchläufen auf.
        settle(0.5)
        let frame = try XCTUnwrap(window.contentView?.superview)
        frame.layoutSubtreeIfNeeded()
        try check(window)
        let picture = try XCTUnwrap(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
        frame.cacheDisplay(in: frame.bounds, to: picture)
        return picture
    }
}
