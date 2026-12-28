import SwiftUI

/// Einstellungen (⌘,).
struct SettingsView: View {
    let model: ConversionModel
    @Bindable var settings: AppSettings
    @Bindable var shell: ToMeShellState
    @State var tab = Tab.general
    /// Höhe des Inhalts je Reiter.
    @State private var heights: [Tab: CGFloat] = [:]

    enum Tab: CaseIterable { case general, saving, formats }

    var body: some View {
        Group {
            if shell.usesNewDesign {
                tabs
            } else {
                // Alle Abschnitte zusammen sind höher als ein MacBook-Bildschirm; das Formular lässt sich scrollen.
                Form { general; saving; finder; formats }.formStyle(.grouped).frame(width: 480, height: 640)
            }
        }
        // Beim Wechsel der Sprache alles neu aufbauen.
        .id(settings.language)
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            page(.general) { general; finder }.tabItem { Label(loc("Allgemein", "General"), systemImage: "gearshape") }
            page(.saving) { saving }.tabItem { Label(loc("Speichern", "Saving"), systemImage: "square.and.arrow.down") }
            page(.formats) { formats }.tabItem { Label(loc("Formate", "Formats"), systemImage: "doc.on.doc") }
        }
        // Ohne feste Höhe behält das Fenster beim Wechsel oft die des vorigen Reiters und schneidet den Inhalt ab.
        .frame(height: heights[tab])
    }

    private func page(_ tab: Tab, @ViewBuilder _ content: () -> some View) -> some View {
        Form(content: content).formStyle(.grouped).frame(width: 480).fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[tab] = $0 }
            .tag(tab)
    }

    // Im Reiter steht der Name von „Allgemein“ und „Speichern“ schon oben, dort entfällt die Überschrift.

    private var general: some View {
        Section(shell.usesNewDesign ? "" : loc("Allgemein", "General")) {
            Picker(loc("Sprache der App:", "App language:"), selection: $settings.language) {
                Text(loc("Wie System (Standard)", "Same as system (default)")).tag(AppLanguage?.none)
                ForEach(AppLanguage.allCases, id: \.self) { Text(verbatim: $0.displayName).tag(Optional($0)) }
            }
            Text(loc("Fenster wechseln sofort, die Menüleiste nach einem Neustart der App.",
                     "Windows change right away, the menu bar after you restart the app."))
                .font(.callout).foregroundStyle(.secondary)
            Toggle(loc("Neues Design (Vorschau)", "New design (preview)"), isOn: $shell.usesNewDesign)
        }
    }

    private var saving: some View {
        Section(shell.usesNewDesign ? "" : loc("Speicherort", "Save location")) {
            Picker(loc("Kopien speichern:", "Save copies:"), selection: $settings.location) {
                LocationChoices()
            }
            LabeledContent(loc("Fester Ordner:", "Fixed folder:")) {
                HStack {
                    Text(verbatim: settings.fixedFolder?.lastPathComponent ?? loc("Nicht gewählt", "Not chosen"))
                        .foregroundStyle(.secondary)
                        .lineLimit(shell.usesNewDesign ? 1 : nil)
                        .truncationMode(.middle)
                        .help(settings.fixedFolder?.path ?? "")
                    Button(loc("Wählen …", "Choose…")) { model.saver.chooseFixedFolder() }
                }
            }
            Text(loc("Eingefügte Bilder und Texte landen immer im festen Ordner.",
                     "Pasted images and text are always saved in the fixed folder."))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var finder: some View {
        Section(loc("Rechtsklick im Finder", "Right-click in the Finder")) {
            Toggle(loc("Mitteilung, wenn die Umwandlung fertig ist", "Notify when the conversion is finished"),
                   isOn: $settings.notifiesWhenDone)
            Text(loc("Erscheint keine Mitteilung, erlaube sie unter Systemeinstellungen → Mitteilungen → Conv to me.",
                     "If no notification appears, allow it in System Settings → Notifications → Conv to me."))
                .font(.callout).foregroundStyle(.secondary)
            Text(loc("Einträge ein- und ausblenden: Systemeinstellungen → Tastatur → Tastaturkurzbefehle → Dienste.",
                     "Show or hide entries: System Settings → Keyboard → Keyboard Shortcuts → Services."))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var formats: some View {
        Section(loc("Bilder", "Images")) { ImageOptions(settings: settings) }
        Section(loc("Video und Audio", "Video and audio")) {
            VideoOptions(settings: settings)
            AudioOptions(settings: settings)
        }
        Section(loc("Dokumente", "Documents")) {
            DocumentOptions(settings: settings)
            MarkdownOptions(settings: settings)
        }
        Section(loc("Tabellen und Text", "Tables and text")) {
            TableOptions(settings: settings)
            CSVOptions(settings: settings)
            TextOptions(settings: settings)
        }
    }
}
