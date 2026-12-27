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
            for url in urls {
                if url.hasDirectoryPath {
                    print("ORDNER \(folders.choose(suggestion: url, message: "") != nil)")
                    continue
                }
                await model.open([url])
                for format in model.formats {
                    model.convert(to: format)
                    await model.finish()
                    print(format.fileExtension, model.showsSaved ? model.lastSaved!.lastPathComponent : "nicht gespeichert",
                          model.message ?? "")
                }
            }
            fflush(stdout)
            NSApp.terminate(nil)
        }
    }
}
#endif
