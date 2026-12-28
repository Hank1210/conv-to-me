import SwiftUI

/// Einstellungen (⌘,).
struct SettingsView: View {
    let model: ConversionModel
    @Bindable var settings: AppSettings
    @Bindable var shell: ToMeShellState

    var body: some View {
        Form {
            Section(loc("Allgemein", "General")) {
                Picker(loc("Sprache der App:", "App language:"), selection: $settings.language) {
                    Text(loc("Wie System (Standard)", "Same as system (default)")).tag(AppLanguage?.none)
                    ForEach(AppLanguage.allCases, id: \.self) { Text(verbatim: $0.displayName).tag(Optional($0)) }
                }
                Text(loc("Fenster wechseln sofort, die Menüleiste nach einem Neustart der App.",
                         "Windows change right away, the menu bar after you restart the app."))
                    .font(.callout).foregroundStyle(.secondary)
                Toggle(loc("Neues Design (Vorschau)", "New design (preview)"), isOn: $shell.usesNewDesign)
            }
            Section(loc("Speicherort", "Save location")) {
                Picker(loc("Kopien speichern:", "Save copies:"), selection: $settings.location) {
                    Text(loc("Neben dem Original", "Next to the original")).tag(SaveLocation.besideOriginal)
                    Text(loc("In einem festen Ordner", "In a fixed folder")).tag(SaveLocation.fixedFolder)
                }
                LabeledContent(loc("Fester Ordner:", "Fixed folder:")) {
                    HStack {
                        Text(verbatim: settings.fixedFolder?.lastPathComponent ?? loc("Nicht gewählt", "Not chosen"))
                            .foregroundStyle(.secondary)
                            .help(settings.fixedFolder?.path ?? "")
                        Button(loc("Wählen …", "Choose…")) { model.saver.chooseFixedFolder() }
                    }
                }
                Text(loc("Eingefügte Bilder und Texte landen immer im festen Ordner.",
                         "Pasted images and text are always saved in the fixed folder."))
                    .font(.callout).foregroundStyle(.secondary)
            }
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
        .formStyle(.grouped)
        // Alle Abschnitte zusammen sind höher als ein MacBook-Bildschirm; das Formular lässt sich scrollen.
        .frame(width: 480, height: 640)
        // Beim Wechsel der Sprache alles neu aufbauen.
        .id(settings.language)
    }
}
