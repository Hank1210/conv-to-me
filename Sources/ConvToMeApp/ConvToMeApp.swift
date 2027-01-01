import ConvertEngine
import SwiftUI
import ToMeKit

/// Feste Kennungen der App. Der Bundle-Identifier steht in Support/ConvToMe-Info.plist.
enum AppIdentity {
    static let name = "Conv to me"
    /// In jeder Sprache englisch, wie bei den Schwester-Apps.
    static let claim = "Drop. Convert. Done."
    /// Alle verfügbaren Backends; neue werden nur hier eingetragen.
    static let registry: ConverterRegistry = {
        var registry = ConverterRegistry([ImageIOConverter(), DocumentConverter(), MarkdownConverter(), DataConverter(),
                                          AVFoundationConverter()])
        // Für Version 2, einzuschalten mit `swift build -Xswiftc -DWITH_FFMPEG`.
        #if WITH_FFMPEG
        if let ffmpeg = FFmpegConverter(in: helpers) { registry.register(ffmpeg) }
        #endif
        #if WITH_MARKITDOWN
        if let markItDown = MarkItDownConverter(in: helpers) { registry.register(markItDown) }
        #endif
        return registry
    }()
    /// Platz für Programme optionaler Backends.
    static let helpers = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers", isDirectory: true)
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–" }
}

@main
struct ConvToMeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var family = ToMeFamily()

    var body: some Scene {
        Window(AppIdentity.name, id: "main") {
            MainView(model: delegate.model, shell: delegate.shell)
                .background(WindowHook { delegate.attach($0) })
        }
        .defaultSize(delegate.shell.usesNewDesign ? DesignView.defaultSize : CGSize(width: 520, height: 400))
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(loc("Über \(AppIdentity.name)", "About \(AppIdentity.name)")) { delegate.showAbout() }
            }
            CommandGroup(replacing: .newItem) { FileCommands(model: delegate.model, shell: delegate.shell) }
            CommandGroup(replacing: .pasteboard) {
                Button(loc("Einfügen", "Paste")) { Task { await delegate.model.paste() } }.keyboardShortcut("v")
            }
            CommandGroup(after: .sidebar) { ShellCommands(shell: delegate.shell) }
            CommandMenu(loc("to-me-Familie", "to-me Family")) {
                ToMeFamilyMenu(family: family, learnMore: loc("Mehr erfahren", "Learn More"))
            }
        }

        Settings {
            SettingsView(model: delegate.model, settings: delegate.model.settings, shell: delegate.shell)
        }
    }
}

private struct FileCommands: View {
    let model: ConversionModel
    let shell: ToMeShellState

    var body: some View {
        if shell.usesNewDesign {
            Button(loc("Neu beginnen", "Start Over")) { model.startOver() }
                .keyboardShortcut("n")
                .disabled(!model.canStartOver)
        }
        Button(loc("Öffnen …", "Open…")) { model.showOpenPanel() }
            .keyboardShortcut("o")
            .disabled(model.isConverting)
        Divider()
        Button(loc("Im Finder zeigen", "Show in Finder")) { model.showInFinder() }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(model.saved.isEmpty)
    }
}

/// Meldet das Fenster, bevor es zu sehen ist.
private struct WindowHook: NSViewRepresentable {
    let attach: (NSWindow) -> Void

    final class HookView: NSView {
        var attach: (NSWindow) -> Void = { _ in }
        override func viewWillMove(toWindow window: NSWindow?) { if let window { attach(window) } }
    }

    func makeNSView(context: Context) -> HookView {
        let view = HookView()
        view.attach = attach
        return view
    }

    func updateNSView(_ view: HookView, context: Context) {}
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    #if SELFTEST
    let model = SelfTest.model
    #else
    let model = ConversionModel()
    #endif

    let shell = ToMeShellState(recents: ToMeRecents(store: .system))

    /// `false`, wenn die App nur für einen Dienst oder eine Mitteilung gestartet wurde und das Fenster verborgen bleibt.
    private var showsWindow = true
    private var isLaunched = false
    private weak var mainWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private var wasAskedToOpen = false
    #if !SELFTEST
    private lazy var notifier = Notifier(answered: { [unowned self] in quitIfHidden() })
    #endif
    private lazy var services = FinderServices(
        model: model, showWindow: { [unowned self] in showWindow() },
        report: { [unowned self] outcome in
            #if !SELFTEST
            await notifier.report(outcome, notifies: model.settings.notifiesWhenDone)
            #endif
        },
        becameIdle: { [unowned self] in quitIfHidden() })

    func applicationWillFinishLaunching(_ notification: Notification) {
        #if !SELFTEST
        // Vor dem Ende des Starts, sonst geht der Klick auf eine Mitteilung verloren, der die App startet.
        _ = notifier
        #endif
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let isHiddenLaunch = Self.isServiceLaunch(NSAppleEventManager.shared().currentAppleEvent)
            || notification.userInfo?[NSApplication.launchUserNotificationUserInfoKey] != nil
        if isHiddenLaunch, !wasAskedToOpen {
            showsWindow = false
            mainWindow?.orderOut(nil)
        } else {
            mainWindow?.alphaValue = 1
        }
        isLaunched = true
        NSApp.servicesProvider = services
    }

    /// Ob macOS die App nur für einen Dienst gestartet hat. `launchIsDefaultUserInfoKey` reicht dafür nicht: Es ist auch
    /// `false`, wenn die App zuvor unerwartet beendet wurde; das Fenster bliebe dann verborgen.
    static func isServiceLaunch(_ event: NSAppleEventDescriptor?) -> Bool {
        event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsServiceItem)
    }

    /// „Öffnen mit“ im Finder und Ziehen auf das Dock-Symbol.
    func application(_ application: NSApplication, open urls: [URL]) {
        #if SELFTEST
        SelfTest.run(urls)
        #else
        wasAskedToOpen = true
        showWindow()
        Task { await model.open(urls) }
        #endif
    }

    /// Klick auf das Dock-Symbol, während die App ohne Fenster arbeitet.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !showsWindow { showWindow() }
        return true
    }

    /// Beendet erst, wenn die Umwandlungen ihre Arbeitsdateien aufgeräumt haben; bei Videos können das viele GB sein.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.isConverting || services.isConverting else { return .terminateNow }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = loc("Die Umwandlung läuft noch.", "The conversion is still running.")
        alert.informativeText = loc("Beim Beenden wird sie abgebrochen. Fertige Kopien und Originale bleiben.",
                                    "Quitting cancels it. Finished copies and originals stay.")
        alert.addButton(withTitle: loc("Weiter umwandeln", "Keep converting"))
        alert.addButton(withTitle: loc("Abbrechen und beenden", "Cancel and quit"))
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        Task {
            model.cancel()
            await model.finish()
            await services.cancelAll()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        guard services.isBusy, !model.isConverting else { return showsWindow }
        // Ein Dienst arbeitet noch; danach beendet `quitIfHidden` die App.
        showsWindow = false
        return false
    }

    /// SwiftUI zeigt das Fenster, bevor feststeht, ob die App nur für einen Dienst startet. Bis dahin bleibt es
    /// durchsichtig, sonst blitzte es bei jedem Dienst kurz auf.
    func attach(_ window: NSWindow) {
        mainWindow = window
        if !isLaunched || !showsWindow { window.alphaValue = 0 }
    }

    /// Kein eigenes SwiftUI-Fenster: macOS stellte es sonst beim nächsten Start wieder her, auch bei einem Dienst.
    func showAbout() {
        // Ein geschlossenes Fenster entsteht neu, damit es die gewählte Sprache zeigt.
        let window = aboutWindow.flatMap { $0.isVisible ? $0 : nil } ?? {
            let notices = Notices.attributed(Notices.bundled ?? "")
            let window = NSWindow(contentViewController: NSHostingController(
                rootView: AboutView(version: AppIdentity.version, notices: notices)))
            window.title = loc("Über \(AppIdentity.name)", "About \(AppIdentity.name)")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.center()
            return window
        }()
        aboutWindow = window
        window.makeKeyAndOrderFront(nil)
    }

    private func quitIfHidden() {
        if !showsWindow, !services.isBusy { NSApp.terminate(nil) }
    }

    private func showWindow() {
        showsWindow = true
        NSApp.activate()
        mainWindow?.alphaValue = 1
        mainWindow?.makeKeyAndOrderFront(nil)
    }
}
