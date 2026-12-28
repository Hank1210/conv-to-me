import AppKit
import ConvertEngine

/// Die Einträge im Rechtsklick-Menü des Finders. Angemeldet sind sie unter `NSServices` in der Info.plist: `NSMessage`
/// nennt die Methode hier, `NSUserData` die ID des Zielformats.
@MainActor
final class FinderServices: NSObject {
    static let formats: [OutputFormat] = [.jpeg, .h264, .pdf, .markdown, .m4a]

    struct Outcome: Equatable {
        var saved: [URL] = []
        /// Meldung, wenn etwas nicht geklappt hat.
        var problem: String?
    }

    private let model: ConversionModel
    /// Holt das Fenster nach vorn; ohne Aufruf bleibt es verborgen.
    private let showWindow: () -> Void
    private let report: (Outcome) async -> Void
    /// Wird gerufen, wenn kein Dienst mehr arbeitet.
    private let becameIdle: () -> Void
    private var jobs = 0
    /// Jeder Aufruf arbeitet für sich; das Fenster und seine geöffneten Dateien bleiben, wie sie sind.
    private var running: [ConversionModel] = []
    var isBusy: Bool { jobs > 0 }
    var isConverting: Bool { !running.isEmpty }

    init(model: ConversionModel, showWindow: @escaping () -> Void, report: @escaping (Outcome) async -> Void,
         becameIdle: @escaping () -> Void) {
        self.model = model
        self.showWindow = showWindow
        self.report = report
        self.becameIdle = becameIdle
    }

    /// „In JPG umwandeln“ und die anderen festen Einträge.
    @objc func convertFiles(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        // Die Ablage gilt nur während dieses Aufrufs; gearbeitet wird danach, damit der Finder nicht wartet.
        guard let urls = files(on: pasteboard, error),
              let format = Self.formats.first(where: { $0.id == userData }) else { return becameIdleIfDone() }
        jobs += 1
        Task {
            await report(await convert(urls, to: format))
            jobs -= 1
            becameIdleIfDone()
        }
    }

    /// „Mit Conv to me umwandeln …“
    @objc func openFiles(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let urls = files(on: pasteboard, error) else { return becameIdleIfDone() }
        showWindow()
        if model.isConverting {
            model.message = loc("Eine Umwandlung läuft noch. Warte, bis sie fertig ist.",
                                "A conversion is still running. Wait until it is finished.")
        } else {
            Task { await model.open(urls) }
        }
    }

    func convert(_ urls: [URL], to format: OutputFormat) async -> Outcome {
        let worker = ConversionModel(sharing: model)
        running.append(worker)
        defer { running.removeAll { $0 === worker } }
        await worker.open(urls, for: format)
        if let message = worker.message { return Outcome(problem: message) }
        worker.convert(to: format)
        await worker.finish()

        let count = worker.items.count
        if worker.items.allSatisfy({ $0.status == .skipped }) {
            return Outcome(problem: count == 1 ? loc("Die Datei liegt schon als \(format.name) vor.", "The file is already in \(format.name) format.")
                                               : loc("Die Dateien liegen schon als \(format.name) vor.", "The files are already in \(format.name) format."))
        }
        // Bei einer einzelnen Datei steht der Fehler in `message`, sonst bei den Dateien.
        let failures = worker.items.compactMap { item -> String? in
            if case .failed(let reason) = item.status { reason } else { nil }
        }
        var problem = worker.message
        if worker.isBatch, !failures.isEmpty {
            let more = failures.count > 5 ? "\n…" : ""
            problem = loc("\(failures.count) von \(count) Dateien nicht umgewandelt:", "\(failures.count) of \(count) files not converted:")
                + "\n\n" + failures.prefix(5).joined(separator: "\n") + more
        }
        return Outcome(saved: worker.saved, problem: problem)
    }

    /// Bricht alles ab und wartet, bis die Arbeitsdateien aufgeräumt sind.
    func cancelAll() async {
        let models = running
        models.forEach { $0.cancel() }
        for model in models { await model.finish() }
    }

    private func files(on pasteboard: NSPasteboard, _ error: AutoreleasingUnsafeMutablePointer<NSString>) -> [URL]? {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        if let urls, !urls.isEmpty { return urls }
        error.pointee = loc("Es wurden keine Dateien übergeben.", "No files were provided.") as NSString
        return nil
    }

    private func becameIdleIfDone() { if !isBusy { becameIdle() } }
}
