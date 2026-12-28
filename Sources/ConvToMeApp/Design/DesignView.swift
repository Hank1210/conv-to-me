import ConvertEngine
import SwiftUI

/// Wählt zwischen bisheriger Oberfläche und neuem Design.
struct MainView: View {
    let model: ConversionModel
    let shell: ToMeShellState

    var body: some View {
        if shell.usesNewDesign {
            DesignView(model: model, shell: shell)
        } else {
            ContentView(model: model).frame(minWidth: 500, minHeight: model.isBatch ? 480 : 360)
        }
    }
}

/// Neues Design: füllt das gemeinsame Fenster-Gerüst mit den Inhalten von Conv to me.
struct DesignView: View {
    static let minimumSize = CGSize(width: 920, height: 560)
    static let minimumCanvasWidth: CGFloat = 440
    static let defaultSize = CGSize(width: 1100, height: 700)

    @Bindable var model: ConversionModel
    let shell: ToMeShellState
    @State private var isDropTarget = false

    var body: some View {
        ToMeWindow(state: shell, title: model.title, subtitle: model.kindAndSize, badge: badge, minimumSize: Self.minimumSize,
                   minimumCanvasWidth: Self.minimumCanvasWidth) {
            ToMeRecentList(recents: shell.recents, title: loc("Zuletzt verwendet", "Recent"),
                           emptyText: loc("Noch keine Dateien", "No files yet"),
                           clearTitle: loc("Liste leeren", "Clear List"), symbol: "doc") { url in
                Task { await model.openRecent(url) }
            }
            .disabled(model.isConverting)
        } canvas: {
            ZStack { canvas }
                .animation(ToMeTokens.fade, value: contentKind)
                .overlay {
                    if isDropTarget { Rectangle().strokeBorder(Color.accentColor, lineWidth: 4).transition(.opacity) }
                }
                .animation(ToMeTokens.fade, value: isDropTarget)
                .contentShape(Rectangle())
                .onDrop(of: FileDrop.types, isTargeted: $isDropTarget) { FileDrop.handle($0, model: model) }
        } inspector: {
            DesignInspector(model: model, settings: model.settings)
        } status: {
            DesignStatus(model: model)
        } statusTools: {
            EmptyView()
        }
        .toolbar(id: shell.toolbarID) { toolbar }
        .alert(model.message ?? "", isPresented: Binding(get: { model.message != nil },
                                                        set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        }
        .onAppear { shell.recents.reload() }
        .onChange(of: recentFile, initial: true) { if let recentFile { shell.recents.note(recentFile) } }
        // Beim Wechsel der Sprache alles neu aufbauen.
        .id(model.settings.language)
    }

    /// Für „Zuletzt verwendet“: nur eine einzeln geöffnete Datei. Eingefügtes liegt in einem temporären Ordner.
    private var recentFile: URL? { model.file.flatMap { $0.isPasted ? nil : $0.url } }

    // MARK: Arbeitsfläche

    private enum ContentKind { case empty, file, list }
    private var contentKind: ContentKind { model.items.isEmpty ? .empty : model.isBatch ? .list : .file }

    @ViewBuilder private var canvas: some View {
        if model.isBatch {
            BatchList(items: model.items)
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .safeAreaInset(edge: .bottom, spacing: 0) { FormatBar(model: model) }
                .transition(.opacity)
        } else if let file = model.file {
            FilePreview(file: file)
                .safeAreaInset(edge: .bottom, spacing: 0) { FormatBar(model: model) }
                .background(Color(nsColor: .underPageBackgroundColor))
                .transition(.opacity)
        } else {
            emptyState.transition(.opacity)
        }
    }

    private var emptyState: some View {
        ToMeEmptyState(icon: NSApp.applicationIconImage, name: AppIdentity.name, claim: AppIdentity.claim,
                       text: loc("Dateien hierher ziehen", "Drop files here"),
                       buttonTitle: loc("Datei wählen …", "Choose File…")) { model.showOpenPanel() }
    }

    // MARK: Toolbar

    /// Anpassbar über „Symbolleiste anpassen …“. Fest ist die Hauptaktion: An ihr hängt ↩.
    @ToolbarContentBuilder private var toolbar: some CustomizableToolbarContent {
        ToolbarItem(id: "startOver", placement: .navigation) {
            icon(loc("Neu beginnen", "Start Over"), "xmark.circle",
                 help: loc("Dateien schließen und neu beginnen (⌘N); die Dateien bleiben unverändert",
                           "Close the files and start over (⌘N); the files stay unchanged")) { model.startOver() }
                .disabled(!model.canStartOver)
        }
        ToolbarItem(id: "open", placement: .primaryAction) {
            icon(loc("Öffnen", "Open"), "folder", help: loc("Dateien öffnen (⌘O)", "Open files (⌘O)")) { model.showOpenPanel() }
                .disabled(model.isConverting)
        }
        ToolbarItem(id: "showInFinder", placement: .primaryAction) {
            icon(loc("Im Finder zeigen", "Show in Finder"), "arrow.up.forward.square",
                 help: loc("Zuletzt gespeicherte Kopien im Finder zeigen (⇧⌘R)",
                           "Show the copies saved last in the Finder (⇧⌘R)")) { model.showInFinder() }
                .disabled(model.saved.isEmpty)
        }
        ToolbarItem(id: "inspector", placement: .primaryAction) {
            icon(loc("Inspektor", "Inspector"), "sidebar.trailing",
                 help: loc("Inspektor ein- oder ausblenden (⌥⌘I)", "Show or hide the inspector (⌥⌘I)")) {
                shell.showsInspector.toggle()
            }
        }
        ToolbarItem(id: "main", placement: .primaryAction) { mainAction }
            .customizationBehavior(.disabled)
    }

    /// In der Toolbar ist `title` auch die Beschriftung unter dem Symbol und im Anpassen-Fenster.
    private func icon(_ title: String, _ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol) }.help(help)
    }

    /// Der einzige farbige Knopf im Fenster: die Abkürzung für das zuletzt benutzte Format.
    private var mainAction: some View {
        let format = model.mainFormat
        return Button(format.map { loc("In \($0.name) umwandeln", "Convert to \($0.name)") } ?? loc("Umwandeln", "Convert")) {
            if let format { model.convertOnce(to: format) }
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.return, modifiers: [])
        .help(loc("Umwandeln und als Kopie speichern (↩); das Original bleibt unverändert",
                  "Convert and save as a copy (↩); the original stays unchanged"))
        .disabled(format == nil || model.isConverting)
    }

    private var badge: ToMeBadge { Self.localBadge }
    static var localBadge: ToMeBadge {
        ToMeBadge(title: loc("Lokal", "Local"), symbol: "lock",
                  help: loc("Alles bleibt auf diesem Mac; die App hat keinen Netzwerkzugriff.",
                            "Everything stays on this Mac; the app has no network access."))
    }
}

extension ConversionModel {
    /// Format der Hauptaktion: das zuletzt für diesen Dateityp benutzte, sonst das erste angebotene.
    var mainFormat: OutputFormat? { preferredFormat ?? formats.first }

    /// Aus „Zuletzt verwendet“. Die Liste kann eine Datei noch nennen, die es nicht mehr gibt.
    func openRecent(_ url: URL) async {
        do {
            _ = try url.checkResourceIsReachable()
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            message = loc("„\(url.lastPathComponent)“ gibt es an diesem Ort nicht mehr.",
                          "“\(url.lastPathComponent)” is no longer at this location.")
            return
        } catch {}
        await open([url])
    }

    /// Für Knöpfe mit Kürzel: Eine gehaltene Taste soll nicht eine Kopie nach der anderen anlegen.
    func convertOnce(to format: OutputFormat) {
        if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
        convert(to: format)
    }
}

/// Seitenleiste und Inspektor im Menü „Darstellung“. Ohne neues Design leer.
struct ShellCommands: View {
    let shell: ToMeShellState

    var body: some View {
        if shell.usesNewDesign {
            Button(shell.showsSidebar ? loc("Seitenleiste ausblenden", "Hide Sidebar")
                                      : loc("Seitenleiste einblenden", "Show Sidebar")) { shell.showsSidebar.toggle() }
                .keyboardShortcut("s", modifiers: [.command, .control])
            Button(shell.showsInspector ? loc("Inspektor ausblenden", "Hide Inspector")
                                        : loc("Inspektor einblenden", "Show Inspector")) { shell.showsInspector.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
            Divider()
            Button(loc("Symbolleiste anpassen …", "Customize Toolbar…")) {
                NSApp.sendAction(#selector(NSWindow.runToolbarCustomizationPalette(_:)), to: nil, from: nil)
            }
        }
    }
}
