import SwiftUI

/// Einstellungen (⌘,).
struct SettingsView: View {
    let model: ConversionModel
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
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
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}
