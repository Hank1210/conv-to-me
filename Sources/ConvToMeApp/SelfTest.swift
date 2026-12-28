#if SELFTEST
import AppKit
import ConvertEngine

/// Nur für Scripts/test-sandbox.sh, in der normalen App nicht enthalten. Wandelt übergebene Dateien in alle Formate um
/// und meldet jeden Schritt. Den Zugriff gibt `open -a`, wie beim Hineinziehen.
@MainActor
enum SelfTest {
    private static let folders = FolderAccess(defaults: .standard) { suggestion, _ in suggestion }
    static let model = ConversionModel(askForFolder: { _, _ in
        print("GEFRAGT")
        return nil
    })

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
                await model.open([url])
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
