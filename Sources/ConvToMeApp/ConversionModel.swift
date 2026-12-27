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

/// Zustand des Fensters: die geöffnete Datei und ihre Umwandlung.
@MainActor @Observable
final class ConversionModel {
    private(set) var file: InputFile?
    private(set) var formats: [OutputFormat] = []
    private(set) var isConverting = false
    private(set) var progress = 0.0
    /// Zuletzt gespeicherte Datei, für „Im Finder zeigen“.
    private(set) var lastSaved: URL?
    /// Zeigt den Hinweis „Fertig“, bis er ausgeblendet wird.
    var showsSaved = false
    var message: String?

    let settings: AppSettings
    @ObservationIgnored let saver: OutputSaver
    @ObservationIgnored private let registry: ConverterRegistry
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Zählt Ladevorgänge. Eine langsame ältere Datei darf eine neuere nicht ersetzen.
    @ObservationIgnored private var generation = 0

    init(registry: ConverterRegistry = AppIdentity.registry, defaults: UserDefaults = .standard,
         askForFolder: @escaping FolderAccess.Ask = FolderAccess.askWithPanel) {
        self.registry = registry
        settings = AppSettings(defaults: defaults)
        saver = OutputSaver(settings: settings, folders: FolderAccess(defaults: defaults, ask: askForFolder))
    }

    /// Das zuletzt für diesen Typ gewählte Format, zum Hervorheben.
    var preferredFormat: OutputFormat? {
        guard let id = file.flatMap({ settings.lastFormat(for: $0.type) }) else { return nil }
        return formats.first { $0.id == id }
    }

    // MARK: Laden

    func open(_ urls: [URL]) async {
        guard !isConverting, let url = urls.first else { return }
        guard urls.count == 1 else {
            message = loc("Bitte öffne vorerst nur eine Datei auf einmal.", "Please open one file at a time for now.")
            return
        }
        await load(url, isPasted: false)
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
        await load(url, isPasted: true)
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
        guard panel.runModal() == .OK else { return }
        Task { await open(panel.urls) }
    }

    private func load(_ url: URL, isPasted: Bool) async {
        generation += 1
        let current = generation
        let found = await Task.detached { () -> InputFile? in
            guard let type = InputType.detect(url) else { return nil }
            let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return InputFile(url: url, type: type, bytes: bytes, isPasted: isPasted)
        }.value
        guard current == generation, !isConverting else { return }
        let formats = found.map { registry.outputs(for: $0.type) } ?? []
        guard let found, !formats.isEmpty else {
            message = loc("„\(url.lastPathComponent)“ wird noch nicht unterstützt oder ist beschädigt.",
                          "“\(url.lastPathComponent)” is not supported yet or is damaged.")
            return
        }
        if let old = file, old.isPasted { try? FileManager.default.removeItem(at: old.url.deletingLastPathComponent()) }
        file = found
        self.formats = formats
        showsSaved = false
    }

    // MARK: Umwandeln

    func convert(to format: OutputFormat) {
        guard !isConverting, let file else { return }
        isConverting = true
        progress = 0
        showsSaved = false
        task = Task {
            // Sonst schläft der Mac bei einem langen Video ein.
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Converting")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                let planned = ConversionJob(source: file.url, inputType: file.type, format: format,
                                            folder: try saver.folder(isPasted: file.isPasted))
                let job = ConversionJob(source: file.url, inputType: file.type, format: format, options: settings.options,
                                        destination: try saver.prepare(planned.destination, source: file.url))
                let runner = ConversionRunner(registry: registry) { [saver] result, destination in
                    try await saver.save(result, to: destination, source: file.url)
                }
                lastSaved = try await runner.run(job) { value in
                    Task { @MainActor in self.progress = value }
                }
                settings.remember(format, for: file.type)
                showsSaved = true
            } catch is CancellationError {
                // Abgebrochen vom Nutzer, dazu braucht es keine Meldung.
            } catch {
                message = ErrorText.converting(error, file: file.url.lastPathComponent)
            }
            isConverting = false
        }
    }

    func cancel() { task?.cancel() }

    /// Wartet auf das Ende der laufenden Umwandlung.
    func finish() async { await task?.value }

    func showInFinder() {
        guard let lastSaved else { return }
        NSWorkspace.shared.activateFileViewerSelecting([lastSaved])
        showsSaved = false
    }
}
