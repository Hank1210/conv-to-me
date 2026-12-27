import ConvertEngine
import SwiftUI

/// Feste Kennungen der App. Der Bundle-Identifier steht in Support/ConvToMe-Info.plist.
enum AppIdentity {
    static let name = "Conv to me"
    /// Alle verfügbaren Backends; neue werden nur hier eingetragen.
    static let registry = ConverterRegistry([ImageIOConverter(), DocumentConverter(), MarkdownConverter(), DataConverter()])
}

@main
struct ConvToMeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window(AppIdentity.name, id: "main") {
            ContentView(model: delegate.model)
        }
        .defaultSize(width: 520, height: 400)
        .commands {
            CommandGroup(replacing: .newItem) { FileCommands(model: delegate.model) }
            CommandGroup(replacing: .pasteboard) {
                Button(loc("Einfügen", "Paste")) { Task { await delegate.model.paste() } }.keyboardShortcut("v")
            }
        }

        Settings {
            SettingsView(model: delegate.model, settings: delegate.model.settings)
        }
    }
}

private struct FileCommands: View {
    let model: ConversionModel

    var body: some View {
        Button(loc("Öffnen …", "Open…")) { model.showOpenPanel() }
            .keyboardShortcut("o")
            .disabled(model.isConverting)
        Divider()
        Button(loc("Im Finder zeigen", "Show in Finder")) { model.showInFinder() }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(model.lastSaved == nil)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    #if SELFTEST
    let model = SelfTest.model
    #else
    let model = ConversionModel()
    #endif

    /// „Öffnen mit“ im Finder und Ziehen auf das Dock-Symbol.
    func application(_ application: NSApplication, open urls: [URL]) {
        #if SELFTEST
        SelfTest.run(urls)
        #else
        Task { await model.open(urls) }
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
