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
    static let defaultSize = CGSize(width: 1100, height: 700)

    @Bindable var model: ConversionModel
    let shell: ToMeShellState
    @State private var isDropTarget = false

    var body: some View {
        ToMeWindow(state: shell, title: model.title, subtitle: model.kindAndSize, badge: badge, minimumSize: Self.minimumSize) {
            // Platzhalter, bis die Liste der zuletzt verwendeten Dateien kommt.
            placeholder(loc("Zuletzt verwendet", "Recent"), loc("Noch keine Dateien", "No files yet")).listStyle(.sidebar)
        } canvas: {
            // Mit geöffneten Dateien vorläufig die bisherige Oberfläche.
            if model.items.isEmpty { emptyState } else { ContentView(model: model) }
        } inspector: {
            placeholder(loc("Optionen", "Options"), loc("Noch in der Mitte des Fensters", "Still in the middle of the window"))
        } status: {
            EmptyView()
        } statusTools: {
            EmptyView()
        }
        .toolbar(id: shell.toolbarID) { toolbar }
        // Beim Wechsel der Sprache alles neu aufbauen.
        .id(model.settings.language)
    }

    private var emptyState: some View {
        ToMeEmptyState(icon: NSApp.applicationIconImage, name: AppIdentity.name, claim: AppIdentity.claim,
                       text: loc("Dateien hierher ziehen", "Drop files here"),
                       buttonTitle: loc("Datei wählen …", "Choose File…")) { model.showOpenPanel() }
            .overlay { if isDropTarget { Rectangle().strokeBorder(Color.accentColor, lineWidth: 4) } }
            .contentShape(Rectangle())
            .onDrop(of: FileDrop.types, isTargeted: $isDropTarget) { FileDrop.handle($0, model: model) }
            .onDisappear { isDropTarget = false }
            .alert(model.message ?? "", isPresented: Binding(get: { model.message != nil },
                                                            set: { if !$0 { model.message = nil } })) {
                Button("OK") {}
            }
    }

    private func placeholder(_ title: String, _ text: String) -> some View {
        List { Section(title) { Text(text).foregroundStyle(.secondary) } }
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
            // Gehaltenes ↩ soll nicht eine Kopie nach der anderen anlegen.
            if let format, NSApp.currentEvent.map({ $0.type != .keyDown || !$0.isARepeat }) ?? true { model.convert(to: format) }
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.return, modifiers: [])
        .help(loc("Umwandeln und als Kopie speichern (↩); das Original bleibt unverändert",
                  "Convert and save as a copy (↩); the original stays unchanged"))
        .disabled(format == nil || model.isConverting)
    }

    private var badge: ToMeBadge {
        ToMeBadge(title: loc("Lokal", "Local"), symbol: "lock",
                  help: loc("Alles bleibt auf diesem Mac; die App hat keinen Netzwerkzugriff.",
                            "Everything stays on this Mac; the app has no network access."))
    }
}

extension ConversionModel {
    /// Format der Hauptaktion: das zuletzt für diesen Dateityp benutzte, sonst das erste angebotene.
    var mainFormat: OutputFormat? { preferredFormat ?? formats.first }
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
