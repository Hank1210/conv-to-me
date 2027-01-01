import AppKit
import ConvertEngine
import SwiftUI
import ToMeKit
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

    func testNewDesignIsOnByDefault() {
        let shell = ToMeShellState(defaults: defaults)
        XCTAssertTrue(shell.usesNewDesign)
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
        shell.usesNewDesign = false
        shell.showsSidebar = false
        shell.showsInspector = false
        let next = ToMeShellState(defaults: defaults)
        XCTAssertFalse(next.usesNewDesign)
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
                    let picture = try await render(MainView(model: model, shell: makeShell()), appearance, size)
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
            let picture = try await render(MainView(model: model, shell: makeShell()), .aqua, DesignView.minimumSize) { window in
                // Ohne Titel- und Symbolleiste, wie bei der bisherigen Oberfläche.
                XCTAssertEqual(window.contentLayoutRect.size, DesignView.minimumSize)
                XCTAssertEqual(Self.splitView(in: window.contentView)?.frame.width, DesignView.minimumSize.width)
            }
            try save(picture, "smallest-\(files)")
        }
    }

    /// Auch mit breit gezogenen Spalten darf das Fenster nie schmaler werden als sein Inhalt.
    func testColumnsAreNeverCutOff() async throws {
        let model = try await makeModel(.de, files: 1)
        let shell = makeShell()
        _ = try await render(MainView(model: model, shell: shell), .aqua, CGSize(width: 1300, height: 700)) { window in
            @MainActor func check(_ step: String, minimum: CGFloat?) throws {
                window.setFrame(CGRect(origin: .zero, size: DesignView.minimumSize), display: true)
                settle(0.6)
                let split = try XCTUnwrap(Self.splitView(in: window.contentView), step)
                XCTAssertEqual(split.convert(split.bounds, to: nil).minX, 0, step)
                XCTAssertEqual(split.frame.width, window.frame.width, step)
                if let minimum { XCTAssertEqual(window.frame.width, minimum, step) }
            }
            try check("übliche Breiten", minimum: DesignView.minimumSize.width)
            window.setFrame(CGRect(x: 0, y: 0, width: 1300, height: 700), display: true)
            settle(0.3)
            let outer = try XCTUnwrap(Self.splitView(in: window.contentView))
            outer.setPosition(ToMeTokens.sidebarWidth.upperBound, ofDividerAt: 0)
            settle(0.3)
            try check("breite Seitenleiste", minimum: 320 + 440 + 280)
            shell.showsSidebar = false
            settle(0.6)
            try check("ohne Seitenleiste", minimum: DesignView.minimumSize.width)
            shell.showsSidebar = true
            settle(0.6)
            try check("wieder mit Seitenleiste", minimum: 320 + 440 + 280)
            shell.showsInspector = false
            settle(0.6)
            // Hier behält macOS die größere Mindestbreite; abgeschnitten wird trotzdem nichts.
            try check("ohne Inspektor", minimum: nil)
        }
    }

    /// Im kleinsten Fenster darf nichts ins Überlaufmenü rutschen, auch beim längsten Format und einem langen Dateinamen.
    func testToolbarFitsSmallestWindow() async throws {
        let name = "Ein sehr langer Dateiname von der Reise ans Meer im letzten Sommer"
        let movie = folder.appendingPathComponent(name + ".mov"), text = folder.appendingPathComponent(name + ".txt")
        try Data([0, 0, 0, 20] + Array("ftypqt  ".utf8) + [0, 0, 0, 0] + Array("qt  ".utf8)).write(to: movie)
        try Data("Grüße vom Meer".utf8).write(to: text)
        for language in AppLanguage.allCases {
            for (file, showsInspector) in [(movie, false), (movie, true), (text, true)] {
                let model = try await makeModel(language, files: 0)
                await model.open([file])
                if file == movie { XCTAssertEqual(model.selectedFormat, .h264) }
                let shell = makeShell()
                shell.showsInspector = showsInspector
                let name = "\(language.rawValue)-toolbar-\(file.pathExtension)-\(showsInspector ? "inspector" : "plain")"
                let picture = try await render(MainView(model: model, shell: shell), .aqua, DesignView.minimumSize) { window in
                    let toolbar = try XCTUnwrap(window.toolbar)
                    XCTAssertTrue(toolbar.allowsUserCustomization)
                    let ids = toolbar.items.map(\.itemIdentifier.rawValue)
                    for id in ["startOver", "open", "showInFinder", "inspector"] { XCTAssertTrue(ids.contains(id), "\(id) fehlt in \(ids)") }
                    let hidden = toolbar.items.filter { $0.view != nil && toolbar.visibleItems?.contains($0) != true }
                    XCTAssertEqual(hidden.map(\.label), [], name)
                    XCTAssertEqual(window.title, file.lastPathComponent)
                    XCTAssertEqual(window.subtitle, model.kindAndSize)
                }
                try save(picture, name)
            }
        }
    }

    /// Jede Dateiart mit ihren Abschnitten, in der schmalsten Spalte. Nichts darf breiter sein als die Spalte.
    func testInspectorFitsNarrowestColumn() async throws {
        let mov = Data([0, 0, 0, 20] + Array("ftypqt  ".utf8) + [0, 0, 0, 0] + Array("qt  ".utf8))
        let samples: [(name: String, data: Data)] = [
            ("film.mov", mov), ("notiz.md", Data("# Titel".utf8)), ("notiz.txt", Data("Grüße".utf8)),
            ("preise.csv", Data("a;b\n1;2\n".utf8)), ("liste.json", Data(#"[{"a":1}]"#.utf8)),
        ]
        let size = CGSize(width: ToMeTokens.inspectorWidth.lowerBound, height: 620)
        for language in AppLanguage.allCases {
            let model = try await makeModel(language, files: 1)
            model.settings.location = .fixedFolder
            model.settings.fixedFolder = folder.appendingPathComponent("Umgewandelte Dateien aus dem Urlaub")
            func check(_ name: String) async throws {
                let view = DesignInspector(model: model, settings: model.settings)
                let picture = try await render(view, .aqua, size) { window in
                    let scroll = try XCTUnwrap(Self.scrollView(in: window.contentView), name)
                    let content = try XCTUnwrap(scroll.documentView)
                    XCTAssertLessThanOrEqual(content.frame.width, scroll.contentSize.width, name)
                    XCTAssertEqual(window.contentLayoutRect.width, size.width, name)
                }
                try save(picture, "\(language.rawValue)-inspector-\(name)")
            }
            try await check("png")
            for sample in samples {
                let url = folder.appendingPathComponent(sample.name)
                try sample.data.write(to: url)
                await model.open([url])
                XCTAssertEqual(model.file?.url, url, sample.name)
                try await check(url.pathExtension)
            }
            await model.open(imageData: try Data(contentsOf: folder.appendingPathComponent("Urlaub am Meer 1.png")))
            XCTAssertEqual(model.file?.isPasted, true)
            try await check("pasted")
            model.startOver()
            try await check("empty")
        }
    }

    /// Fünf Formate und vier Kodierungen, mehr bietet keine Datei an. Die Leiste muss in die schmalste Arbeitsfläche passen.
    func testFormatBarFitsSmallestCanvas() async throws {
        let file = folder.appendingPathComponent("Notiz.txt")
        try Data("Grüße vom Meer".utf8).write(to: file)
        for language in AppLanguage.allCases {
            let model = try await makeModel(language, files: 0)
            await model.open([file])
            XCTAssertEqual(model.formats.count, 9)
            let space = CGSize(width: DesignView.minimumCanvasWidth, height: 300)
            let bar = NSHostingController(rootView: FormatBar(model: model)).sizeThatFits(in: space)
            XCTAssertLessThanOrEqual(bar.width, space.width, "\(language)")
            XCTAssertLessThanOrEqual(bar.height, 160, "\(language)")
            let picture = try await render(MainView(model: model, shell: makeShell()), .aqua, DesignView.minimumSize)
            try save(picture, "\(language.rawValue)-text")
        }
    }

    func testThumbnails() async throws {
        let image = try await makeModel(.de, files: 1)
        let picture = await FilePreview.thumbnail(for: try XCTUnwrap(image.file), scale: 1)
        XCTAssertEqual(picture?.size, CGSize(width: 900, height: 600))

        // Eingefügtes hat keine Endung.
        let pasted = ConversionModel(defaults: defaults) { _, _ in nil }
        await pasted.open(imageData: try Data(contentsOf: XCTUnwrap(image.file).url))
        let pastedPicture = await FilePreview.thumbnail(for: try XCTUnwrap(pasted.file), scale: 1)
        XCTAssertNotNil(pastedPicture)
        pasted.startOver()

        let page = folder.appendingPathComponent("Seite.html")
        try Data("<h1>Titel</h1>".utf8).write(to: page)
        await image.open([page])
        let pagePicture = await FilePreview.thumbnail(for: try XCTUnwrap(image.file), scale: 1)
        XCTAssertNil(pagePicture, "HTML bekommt nie ein Vorschaubild")
    }

    /// Ergebnis, teilweise fehlgeschlagener Stapel und zuletzt benutztes Format, im kleinsten Fenster.
    func testRendersResults() async throws {
        for language in AppLanguage.allCases {
            for files in [1, 12] {
                let model = try await makeModel(language, files: files)
                if files > 1 { try Data("kaputt".utf8).write(to: model.items[2].file.url) }
                model.convert(to: .jpeg)
                await model.finish()
                XCTAssertEqual(model.saved.count, files == 1 ? 1 : 11)
                let picture = try await render(MainView(model: model, shell: makeShell()), .aqua, DesignView.minimumSize)
                try save(picture, "\(language.rawValue)-done-\(files)")
                if model.isBatch { checkStatusBar(model) }
                for url in model.saved { try FileManager.default.removeItem(at: url) }
            }
        }
    }

    /// Liste, in der eine Datei schon im Zielformat vorliegt, eine fehlt und eine nicht unterstützt wird.
    func testRendersMixedList() async throws {
        for language in AppLanguage.allCases {
            let model = try await makeModel(language, files: 3)
            model.convert(to: .jpeg)
            await model.finish()
            let photo = try XCTUnwrap(model.saved.first), others = model.saved.dropFirst()
            let pictures = model.items.map(\.file.url), odd = folder.appendingPathComponent("Programm.xyz")
            try Data([0, 1, 2]).write(to: odd)
            await model.open([photo] + pictures + [odd])
            try FileManager.default.removeItem(at: pictures[2])
            model.convert(to: .jpeg)
            await model.finish()
            XCTAssertEqual(model.items[0].status, .skipped)
            XCTAssertEqual(model.saved.count, 2)
            let picture = try await render(MainView(model: model, shell: makeShell()), .aqua, DesignView.minimumSize)
            try save(picture, "\(language.rawValue)-mixed")
            checkStatusBar(model)
            for url in [photo] + others + model.saved { try FileManager.default.removeItem(at: url) }
        }
    }

    /// Dunkel und sehr groß. Der Inspektor einzeln: Im ganzen Fenster zeichnet macOS ihn ohne Bildschirm nicht richtig dunkel.
    func testRendersDarkAndLarge() async throws {
        let model = try await makeModel(.de, files: 12)
        try Data("kaputt".utf8).write(to: model.items[2].file.url)
        model.convert(to: .jpeg)
        await model.finish()
        try save(await render(MainView(model: model, shell: makeShell()), .darkAqua, DesignView.defaultSize), "dark-done")
        try save(await render(MainView(model: model, shell: makeShell()), .aqua, CGSize(width: 2560, height: 1400)), "large-list")
        let text = folder.appendingPathComponent("Notiz.txt")
        try Data("Grüße vom Meer".utf8).write(to: text)
        await model.open([text])
        try save(await render(MainView(model: model, shell: makeShell()), .darkAqua, DesignView.defaultSize), "dark-text")
        try save(await render(MainView(model: model, shell: makeShell()), .aqua, CGSize(width: 2560, height: 1400)), "large-text")
        try save(await render(DesignInspector(model: model, settings: model.settings), .darkAqua, CGSize(width: 280, height: 620)),
                 "dark-inspector")
        let settings = SettingsView(model: model, settings: model.settings, shell: makeShell(), tab: .formats)
        try save(await render(settings, .darkAqua, CGSize(width: 480, height: 720)), "dark-settings")
    }

    /// Eine einzelne Datei kommt oben in „Zuletzt verwendet“; mehrere und Eingefügtes nicht.
    func testRecentsFollowTheOpenedFile() async throws {
        let model = try await makeModel(.de, files: 3)
        let files = model.items.map(\.file.url)
        var noted: [URL] = [], cleared = 0
        let recents = ToMeRecents(store: .init(load: { [files[1], files[0]] }, note: { noted.append($0) },
                                               clear: { cleared += 1 }))
        func show() async throws -> NSBitmapImageRep {
            try await render(MainView(model: model, shell: makeShell(recents: recents)), .aqua, DesignView.defaultSize)
        }
        try save(await show(), "recents")
        XCTAssertEqual(noted, [])
        XCTAssertEqual(recents.urls, [files[1], files[0]])

        await model.open([files[0]])
        try save(await show(), "recents-file")
        XCTAssertEqual(noted, [files[0]])
        XCTAssertEqual(recents.urls, [files[0], files[1]])

        await model.open(imageData: try Data(contentsOf: files[0]))
        XCTAssertEqual(model.file?.isPasted, true)
        _ = try await show()
        XCTAssertEqual(noted, [files[0]])
        model.startOver()

        // Die alte Oberfläche führt keine Liste.
        await model.open([files[2]])
        let old = makeShell(recents: recents)
        old.usesNewDesign = false
        _ = try await render(MainView(model: model, shell: old), .aqua, DesignView.defaultSize)
        XCTAssertEqual(noted, [files[0]])

        recents.clear()
        XCTAssertEqual(cleared, 1)
        XCTAssertTrue(recents.urls.isEmpty)
    }

    func testMissingRecentFile() async throws {
        let model = try await makeModel(.de, files: 1)
        let opened = model.file
        await model.openRecent(folder.appendingPathComponent("weg.png"))
        XCTAssertEqual(model.message, "„weg.png“ gibt es an diesem Ort nicht mehr.")
        XCTAssertEqual(model.file, opened)
        model.message = nil
        model.startOver()
        await model.openRecent(try XCTUnwrap(opened).url)
        XCTAssertNil(model.message)
        XCTAssertEqual(model.file, opened)
    }

    /// Speicherort und Hinweis nebeneinander im kleinsten Fenster.
    func testRendersDestination() async throws {
        for language in AppLanguage.allCases {
            let model = try await makeModel(language, files: 1)
            let note = folder.appendingPathComponent("Programm.xyz")
            try Data([0, 1, 2]).write(to: note)
            model.settings.location = .fixedFolder
            await model.open([try XCTUnwrap(model.file).url, note])
            XCTAssertEqual(model.unsupportedCount, 1)
            for (name, target) in [("none", nil), ("long", "Umgewandelte Dateien aus dem Urlaub am Meer im letzten Sommer")] {
                model.settings.fixedFolder = target.map { folder.appendingPathComponent($0) }
                let picture = try await render(MainView(model: model, shell: makeShell()), .aqua, DesignView.minimumSize)
                try save(picture, "\(language.rawValue)-destination-\(name)")
            }
        }
    }

    /// ↩ wandelt in das erste Format um und danach in das zuletzt benutzte.
    func testReturnConvertsToTheLastFormat() async throws {
        let model = try await makeModel(.de, files: 1)
        XCTAssertEqual(model.selectedFormat, .jpeg)
        _ = try await render(MainView(model: model, shell: makeShell()), .aqua, DesignView.defaultSize) { window in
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
        XCTAssertEqual(model.selectedFormat, .tiff)
    }

    /// Das gewählte Format ist ab dem Klick weiß und bleibt es während der Umwandlung, danach und nach einem Fehler.
    func testChosenFormatStaysSelected() async throws {
        let table = folder.appendingPathComponent("Liste.json")
        try Data(#"[{"Ort": "Meer"}]"#.utf8).write(to: table)
        let model = try await makeModel(.de, files: 0)
        await model.open([table])
        XCTAssertEqual(model.formats, [.csv, .markdown])
        XCTAssertEqual(model.selectedFormat, .csv)
        // Auswählen allein wandelt nichts um.
        model.select(.markdown)
        XCTAssertEqual(model.selectedFormat, .markdown)
        XCTAssertFalse(model.isConverting)
        XCTAssertTrue(model.saved.isEmpty)
        model.select(.jpeg)
        XCTAssertEqual(model.selectedFormat, .markdown, "nicht angeboten")
        let size = CGSize(width: 480, height: 140)
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            try save(await render(FormatBar(model: model), appearance, size), "bar-\(appearance == .aqua ? "light" : "dark")")
        }
        model.select(.csv)
        model.convertSelected()
        XCTAssertTrue(model.isConverting)
        XCTAssertEqual(model.selectedFormat, .csv)
        model.select(.markdown)
        XCTAssertEqual(model.selectedFormat, .csv, "während der Umwandlung gesperrt")
        await model.finish()
        XCTAssertEqual(model.selectedFormat, .csv)
        XCTAssertEqual(model.selectedFormat, .csv)
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            try save(await render(FormatBar(model: model), appearance, size), "bar-\(appearance == .aqua ? "light" : "dark")-csv")
            try save(await render(FormatBar(model: model).disabled(true), appearance, size),
                     "bar-\(appearance == .aqua ? "light" : "dark")-csv-busy")
        }

        try Data("kaputt".utf8).write(to: table)
        model.convert(to: try XCTUnwrap(model.formats.first { $0 != .csv }))
        await model.finish()
        XCTAssertNotNil(model.message)
        XCTAssertNotEqual(model.selectedFormat, .csv)
        // Eine neu geöffnete Datei beginnt wieder mit dem zuletzt erfolgreichen Format.
        try Data(#"[{"Ort": "Meer"}]"#.utf8).write(to: table)
        await model.open([table])
        XCTAssertEqual(model.selectedFormat, .csv)
        model.startOver()
        XCTAssertNil(model.selectedFormat)
    }

    /// Sprache und Design wechseln im offenen Fenster; die Toolbar wird dabei neu aufgebaut.
    func testSwitchingWhileTheWindowIsOpen() async throws {
        let model = try await makeModel(.de, files: 1)
        let shell = makeShell()
        _ = try await render(MainView(model: model, shell: shell), .aqua, DesignView.defaultSize) { window in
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
            try save(await render(MainView(model: model, shell: shell), .aqua, CGSize(width: 520, height: 520)), "old-\(files)")
        }
    }

    func testRendersSettings() async throws {
        for language in AppLanguage.allCases {
            let settings = AppSettings(defaults: defaults)
            settings.language = language
            let shell = makeShell()
            shell.usesNewDesign = false
            let view = SettingsView(model: ConversionModel(defaults: defaults), settings: settings, shell: shell)
            try save(await render(view, .aqua, CGSize(width: 480, height: 672)), "\(language.rawValue)-settings")
        }
    }

    /// Im neuen Design drei Reiter, jeder ohne Scrollen auf einem kleinen MacBook-Bildschirm.
    func testRendersSettingsTabs() async throws {
        for language in AppLanguage.allCases {
            let settings = AppSettings(defaults: defaults)
            settings.language = language
            settings.location = .fixedFolder
            settings.fixedFolder = folder.appendingPathComponent("Umgewandelte Dateien aus dem Urlaub am Meer im letzten Sommer")
            for tab in SettingsView.Tab.allCases {
                let view = SettingsView(model: ConversionModel(defaults: defaults), settings: settings, shell: makeShell(), tab: tab)
                let name = "\(language.rawValue)-settings-\(tab)"
                let picture = try await render(view, .aqua, CGSize(width: 480, height: 720)) { window in
                    let scroll = try XCTUnwrap(Self.scrollView(in: window.contentView), name)
                    XCTAssertEqual(scroll.frame.height, tab.height, name)
                    let content = try XCTUnwrap(scroll.documentView).frame.height
                    XCTAssertGreaterThan(content, 100, name)
                    XCTAssertLessThanOrEqual(content, tab.height, name)
                }
                try save(picture, name)
            }
        }
    }

    // MARK: Hilfen

    /// Die Statusleiste muss ungekürzt in die schmalste Arbeitsfläche passen, mit etwas Luft für größere Zahlen.
    private func checkStatusBar(_ model: ConversionModel, line: UInt = #line) {
        let bar = ToMeStatusBar(badge: DesignView.localBadge) { DesignStatus(model: model) } trailing: { EmptyView() }
        let width = NSHostingView(rootView: bar.fixedSize()).fittingSize.width
        XCTAssertGreaterThan(width, 200, line: line)
        XCTAssertLessThanOrEqual(width, DesignView.minimumCanvasWidth - 20, "\(Localization.current)", line: line)
    }

    /// Jedes Testfenster braucht eine eigene Toolbar-Kennung, siehe `toolbarID`.
    private func makeShell(recents: ToMeRecents? = nil) -> ToMeShellState {
        let shell = ToMeShellState(defaults: UserDefaults(suiteName: suite)!, recents: recents)
        shell.usesNewDesign = true
        shell.toolbarID = UUID().uuidString
        return shell
    }

    private func makeModel(_ language: AppLanguage, files: Int) async throws -> ConversionModel {
        let model = ConversionModel(defaults: defaults) { _, _ in nil }
        model.settings.language = language
        let context = CGContext(data: nil, width: 900, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 900, height: 600))
        let image = NSBitmapImageRep(cgImage: context.makeImage()!)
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

    private static func scrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        return view as? NSScrollView ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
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
                        check: (NSWindow) throws -> Void = { _ in }) async throws -> NSBitmapImageRep {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentViewController = NSHostingController(rootView: view)
        window.setFrame(CGRect(origin: .zero, size: size), display: false)
        defer { window.close() }
        // SwiftUI baut Toolbar und Spalten erst in den nächsten Durchläufen auf, das Vorschaubild kommt danach.
        try await Task.sleep(for: .seconds(0.7))
        let frame = try XCTUnwrap(window.contentView?.superview)
        frame.layoutSubtreeIfNeeded()
        try check(window)
        let picture = try XCTUnwrap(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
        frame.cacheDisplay(in: frame.bounds, to: picture)
        return picture
    }
}
