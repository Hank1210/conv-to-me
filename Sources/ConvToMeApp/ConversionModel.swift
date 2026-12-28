import AppKit
import ConvertEngine
import Observation
import UniformTypeIdentifiers

struct InputFile: Equatable, Sendable {
    let url: URL
    let type: UTType
    let bytes: Int
    /// Aus der Zwischenablage oder ohne Datei hineingezogen; die Quelle liegt dann im temporären Ordner der App.
    var isPasted = false
}

/// Eine geöffnete Datei und was aus ihr geworden ist.
struct ConversionItem: Identifiable {
    enum Status: Equatable {
        case waiting, working
        case done(URL)
        /// Liegt schon im Zielformat vor.
        case skipped
        case failed(String)
    }

    let id: Int
    let file: InputFile
    var status = Status.waiting
}

/// Zustand des Fensters: die geöffneten Dateien und ihre Umwandlung.
@MainActor @Observable
final class ConversionModel {
    private(set) var items: [ConversionItem] = []
    /// Zahl der übergebenen Dateien, mit denen die App nichts anfangen kann.
    private(set) var unsupportedCount = 0
    private(set) var formats: [OutputFormat] = []
    private(set) var isConverting = false
    private(set) var progress = 0.0
    /// Beim letzten Mal gespeicherte Dateien, für „Im Finder zeigen“.
    private(set) var saved: [URL] = []
    /// Zeigt den Hinweis „Fertig“, bis er ausgeblendet wird.
    var showsSaved = false
    var message: String?

    let settings: AppSettings
    @ObservationIgnored let saver: OutputSaver
    @ObservationIgnored private let registry: ConverterRegistry
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Womit die fertigen Kopien entstanden sind.
    @ObservationIgnored private var lastRecipe: Recipe?
    /// Zählt Ladevorgänge. Eine langsame ältere Datei darf eine neuere nicht ersetzen.
    @ObservationIgnored private var generation = 0

    init(registry: ConverterRegistry = AppIdentity.registry, defaults: UserDefaults = .standard,
         askForFolder: @escaping FolderAccess.Ask = FolderAccess.askWithPanel) {
        self.registry = registry
        settings = AppSettings(defaults: defaults)
        saver = OutputSaver(settings: settings, folders: FolderAccess(defaults: defaults, ask: askForFolder))
    }

    /// Ein zweites Modell mit denselben Einstellungen und Freigaben, für einen Finder-Dienst.
    init(sharing other: ConversionModel) {
        registry = other.registry
        settings = other.settings
        saver = OutputSaver(sharing: other.saver)
    }

    private struct Recipe: Equatable {
        let format: OutputFormat
        let options: ConversionOptions
        let location: SaveLocation
        let fixedFolder: URL?
    }

    var isBatch: Bool { items.count > 1 }
    /// Die geöffnete Datei, wenn es nur eine ist.
    var file: InputFile? { isBatch ? nil : items.first?.file }
    /// Fertige, fehlgeschlagene und übersprungene Dateien.
    var finishedCount: Int { items.count { $0.status != .waiting && $0.status != .working } }

    /// Zielformate, die erst mit Version 2 kommen, für einen Hinweis.
    var plannedFormats: [OutputFormat] {
        guard let type = items.first?.file.type, items.allSatisfy({ $0.file.type == type }) else { return [] }
        return PlannedFormats.outputs(for: type, missingIn: registry)
    }

    /// Das zuletzt für diesen Typ gewählte Format, zum Hervorheben.
    var preferredFormat: OutputFormat? {
        guard let id = items.lazy.compactMap({ self.settings.lastFormat(for: $0.file.type) }).first else { return nil }
        return formats.first { $0.id == id }
    }

    /// Für die geöffneten Dateien angeklicktes Format. Bleibt auch nach einem Fehler oder Abbruch gewählt.
    private var chosenFormat: OutputFormat?
    /// Das gewählte Format, vor dem ersten Klick das zuletzt für diesen Typ benutzte, sonst das erste angebotene.
    var selectedFormat: OutputFormat? { chosenFormat ?? preferredFormat ?? formats.first }

    /// Wählt nur aus; umgewandelt wird erst mit `convert(to:)`.
    func select(_ format: OutputFormat) {
        guard !isConverting, formats.contains(format) else { return }
        chosenFormat = format
    }

    // MARK: Laden

    /// Mit `format` zählen nur Dateien, die sich so umwandeln lassen oder schon so vorliegen.
    func open(_ urls: [URL], for format: OutputFormat? = nil) async {
        guard !isConverting, !urls.isEmpty else { return }
        await load(urls, isPasted: false, for: format)
    }

    /// Bilddaten ohne Datei, etwa ein Bildschirmfoto aus der Zwischenablage.
    func open(imageData: Data) async {
        await open(pasted: imageData, name: loc("Eingefügtes Bild", "Pasted image"))
    }

    private func open(pasted data: Data, name: String) async {
        guard !isConverting else { return }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Pasted-\(UUID().uuidString)", isDirectory: true)
        let url = folder.appendingPathComponent(name, isDirectory: false)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url)
        } catch {
            message = ErrorText.converting(error, file: url.lastPathComponent)
            return
        }
        await load([url], isPasted: true)
        if file?.url != url { try? FileManager.default.removeItem(at: folder) }
    }

    func paste(from pasteboard: NSPasteboard = .general) async {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL], !urls.isEmpty {
            await open(urls)
        } else if let data = pasteboard.data(forType: .tiff) ?? pasteboard.data(forType: .png) {
            await open(imageData: data)
        } else if let text = pasteboard.string(forType: .string), !text.isEmpty {
            await open(pasted: Data(text.utf8), name: loc("Eingefügter Text", "Pasted text") + ".txt")
        } else {
            message = loc("In der Zwischenablage ist keine Datei, kein Bild und kein Text.",
                          "The clipboard contains no file, image or text.")
        }
    }

    func showOpenPanel() {
        guard !isConverting else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        Task { await open(panel.urls) }
    }

    private func load(_ urls: [URL], isPasted: Bool, for format: OutputFormat? = nil) async {
        generation += 1
        let current = generation
        let registry = registry
        let found = await Task.detached { () -> [InputFile] in
            var seen = Set<URL>()
            return urls.filter { seen.insert($0.standardizedFileURL).inserted }.compactMap { url in
                guard let type = InputType.detect(url) else { return nil }
                let formats = registry.outputs(for: type)
                let fits = format.map { formats.contains($0) || registry.isAlready(type, in: $0) } ?? !formats.isEmpty
                guard fits else { return nil }
                let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return InputFile(url: url, type: type, bytes: bytes, isPasted: isPasted)
            }
        }.value
        guard current == generation, !isConverting else { return }
        guard !found.isEmpty else {
            if urls.count == 1, format == nil, let type = await Task.detached(operation: { InputType.detect(urls[0]) }).value,
               !PlannedFormats.outputs(for: type, missingIn: registry).isEmpty {
                message = loc("„\(urls[0].lastPathComponent)“ kann Conv to me noch nicht umwandeln. Das ist für Version 2 geplant.",
                              "Conv to me cannot convert “\(urls[0].lastPathComponent)” yet. This is planned for version 2.")
                return
            }
            message = urls.count == 1
                ? loc("„\(urls[0].lastPathComponent)“ wird noch nicht unterstützt oder ist beschädigt.",
                      "“\(urls[0].lastPathComponent)” is not supported yet or is damaged.")
                : loc("Keine dieser Dateien wird unterstützt.", "None of these files are supported.")
            return
        }
        let formats = format.map { [$0] } ?? registry.outputs(forAll: found.map(\.type))
        guard !formats.isEmpty else {
            message = loc("Für diese Dateien gibt es kein gemeinsames Zielformat. Öffne nur Dateien einer Art, zum Beispiel nur Bilder.",
                          "These files have no target format in common. Open files of one kind only, for example only images.")
            return
        }
        removePastedFile()
        items = found.enumerated().map { ConversionItem(id: $0.offset, file: $0.element) }
        unsupportedCount = Set(urls.map(\.standardizedFileURL)).count - found.count
        self.formats = formats
        lastRecipe = nil
        chosenFormat = nil
        showsSaved = false
    }

    /// Schließt die geöffneten Dateien. An den Dateien und fertigen Kopien ändert sich nichts.
    func startOver() {
        guard canStartOver else { return }
        // Eine Datei, die noch geladen wird, soll danach nicht doch noch erscheinen.
        generation += 1
        removePastedFile()
        items = []
        formats = []
        unsupportedCount = 0
        lastRecipe = nil
        chosenFormat = nil
        showsSaved = false
    }

    var canStartOver: Bool { !items.isEmpty && !isConverting }

    /// Eingefügtes liegt als Datei im temporären Ordner der App.
    private func removePastedFile() {
        if let file, file.isPasted { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
    }

    // MARK: Umwandeln

    /// Wandelt alle Dateien nacheinander um. Ein Fehler betrifft nur seine Datei. Derselbe Klick noch einmal holt nach,
    /// was nach Abbruch oder Fehlern fehlt; war alles fertig, entstehen neue Kopien.
    func convert(to format: OutputFormat) {
        guard !isConverting, !items.isEmpty else { return }
        isConverting = true
        chosenFormat = format
        progress = 0
        showsSaved = false
        task = Task {
            // Sonst schläft der Mac bei einem langen Video ein.
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Converting")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                try await run(format)
            } catch is CancellationError {
                // Abgebrochen vom Nutzer, dazu braucht es keine Meldung.
            } catch {
                message = ErrorText.converting(error, file: items[0].file.url.lastPathComponent)
            }
            for index in items.indices where items[index].status == .working { items[index].status = .waiting }
            isConverting = false
        }
    }

    private func run(_ format: OutputFormat) async throws {
        let folder = try saver.folder(isPasted: items[0].file.isPasted)
        let options = settings.options
        let recipe = Recipe(format: format, options: options, location: settings.location, fixedFolder: settings.fixedFolder)
        let pending = pendingItems(recipe)
        let destinations = try saver.prepare(pending.map { index in
            let file = items[index].file
            return (file.url, ConversionJob(source: file.url, inputType: file.type, format: format, folder: folder).destination)
        })
        // Erst jetzt: Wer die Frage nach dem Ordner abbricht, behält den bisherigen Stand.
        lastRecipe = recipe
        saved = []
        for index in items.indices {
            if pending.contains(index) {
                items[index].status = .waiting
            } else if registry.isAlready(items[index].file.type, in: format) {
                items[index].status = .skipped
            }
        }

        for (position, index) in pending.enumerated() {
            try Task.checkCancellation()
            let file = items[index].file
            items[index].status = .working
            let job = ConversionJob(source: file.url, inputType: file.type, format: format, options: options,
                                    destination: destinations[position])
            let runner = ConversionRunner(registry: registry) { [saver] result, destination in
                try await saver.save(result, to: destination, source: file.url)
            }
            do {
                let url = try await runner.run(job) { value in
                    Task { @MainActor in
                        // Verspätete Meldungen der vorigen Datei zählen nicht mehr.
                        guard self.items.indices.contains(index), self.items[index].status == .working else { return }
                        self.progress = max(self.progress, (Double(position) + value) / Double(pending.count))
                    }
                }
                items[index].status = .done(url)
                saved.append(url)
                settings.remember(format, for: file.type)
            } catch let error where !(error is CancellationError) {
                let text = ErrorText.converting(error, file: file.url.lastPathComponent)
                items[index].status = .failed(text)
                if !isBatch { message = text }
            }
            progress = Double(position + 1) / Double(pending.count)
        }
        showsSaved = !saved.isEmpty
    }

    /// Was noch umzuwandeln ist. Dateien, die schon im Zielformat vorliegen, gehören nicht dazu.
    private func pendingItems(_ recipe: Recipe) -> [Int] {
        let all = items.indices.filter { !registry.isAlready(items[$0].file.type, in: recipe.format) }
        guard recipe == lastRecipe else { return all }
        let missing = all.filter {
            guard case .done(let url) = items[$0].status else { return true }
            return !FileManager.default.fileExists(atPath: url.path)
        }
        return missing.isEmpty ? all : missing
    }

    func cancel() { task?.cancel() }

    /// Wartet auf das Ende der laufenden Umwandlung.
    func finish() async { await task?.value }

    func showInFinder() {
        guard !saved.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(saved)
        showsSaved = false
    }
}
