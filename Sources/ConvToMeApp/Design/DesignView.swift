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

    let model: ConversionModel
    let shell: ToMeShellState

    var body: some View {
        ToMeWindow(state: shell, title: model.title, subtitle: "", badge: badge, minimumSize: Self.minimumSize) {
            // Platzhalter, bis die Liste der zuletzt verwendeten Dateien kommt.
            placeholder(loc("Zuletzt verwendet", "Recent"), loc("Noch keine Dateien", "No files yet")).listStyle(.sidebar)
        } canvas: {
            // Vorläufig die bisherige Oberfläche.
            ContentView(model: model)
        } inspector: {
            placeholder(loc("Optionen", "Options"), loc("Noch in der Mitte des Fensters", "Still in the middle of the window"))
        } status: {
            EmptyView()
        } statusTools: {
            EmptyView()
        }
        .toolbar(id: shell.toolbarID) {
            ToolbarItem(id: "inspector", placement: .primaryAction) {
                Button { shell.showsInspector.toggle() } label: {
                    Label(loc("Inspektor", "Inspector"), systemImage: "sidebar.trailing")
                }
                .help(loc("Inspektor ein- oder ausblenden (⌥⌘I)", "Show or hide the inspector (⌥⌘I)"))
            }
        }
        // Beim Wechsel der Sprache alles neu aufbauen.
        .id(model.settings.language)
    }

    private func placeholder(_ title: String, _ text: String) -> some View {
        List { Section(title) { Text(text).foregroundStyle(.secondary) } }
    }

    private var badge: ToMeBadge {
        ToMeBadge(title: loc("Lokal", "Local"), symbol: "lock",
                  help: loc("Alles bleibt auf diesem Mac; die App hat keinen Netzwerkzugriff.",
                            "Everything stays on this Mac; the app has no network access."))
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
        }
    }
}
