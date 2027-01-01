#if SELFTEST
import AppKit
import ConvertEngine
import ToMeKit

/// Nur für Scripts/test-sandbox.sh, in der normalen App nicht enthalten. Wandelt übergebene Dateien in alle Formate um
/// und meldet jeden Schritt. Den Zugriff gibt `open -a`, wie beim Hineinziehen.
@MainActor
enum SelfTest {
    private static let folders = FolderAccess(defaults: .standard) { suggestion, _ in suggestion }
    static let model = ConversionModel(askForFolder: { _, _ in
        print("GEFRAGT")
        return nil
    })

    /// „Zuletzt verwendet“: `gemerkt.heic` trägt sich ein. Nach dem Neustart kommt der Zugriff für `letzte-oeffnen`
    /// allein aus der Liste von macOS.
    private static func recent(_ step: String) async {
        let recents = ToMeRecents(store: .system)
        recents.reload()
        switch step {
        case "letzte-oeffnen":
            guard let url = recents.urls.first(where: { $0.lastPathComponent == "gemerkt.heic" }) else { return print("NICHT IN DER LISTE") }
            await model.openRecent(url)
            model.convert(to: .jpeg)
            await model.finish()
            print("GEMERKT", model.showsSaved ? model.saved[0].lastPathComponent : "nicht gespeichert", model.message ?? "")
        default:
            recents.clear()
            print("GELEERT")
        }
        // macOS führt die Liste in einem eigenen Prozess.
        try? await Task.sleep(for: .seconds(1))
    }

    static func run(_ urls: [URL]) {
        Task {
            if urls.count > 1 {
                await model.open(urls)
                model.convert(to: model.formats[0])
                await model.finish()
                print(model.saved.map(\.lastPathComponent).joined(separator: " "), model.message ?? "")
            }
            for url in urls where urls.count == 1 {
                if url.hasDirectoryPath {
                    print("ORDNER \(folders.choose(suggestion: url, message: "") != nil)")
                    continue
                }
                if url.lastPathComponent.hasPrefix("letzte") {
                    await recent(url.deletingPathExtension().lastPathComponent)
                    continue
                }
                await model.open([url])
                if url.lastPathComponent == "gemerkt.heic" {
                    ToMeRecents(store: .system).note(url)
                    try? await Task.sleep(for: .seconds(1))
                    print("EINGETRAGEN")
                    continue
                }
                if url.lastPathComponent.hasPrefix("vorschau"), let file = model.file {
                    print("VORSCHAU \(await FilePreview.thumbnail(for: file, scale: 2) != nil)")
                    continue
                }
                for format in model.formats {
                    model.convert(to: format)
                    await model.finish()
                    print(format.fileExtension, model.showsSaved ? model.saved[0].lastPathComponent : "nicht gespeichert",
                          model.message ?? "")
                }
            }
            fflush(stdout)
            NSApp.terminate(nil)
        }
    }
}
#endif
