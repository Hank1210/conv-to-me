import ConvertEngine
import SwiftUI

/// Rechte Spalte: Optionen, die für die geöffneten Dateien von Bedeutung sind, und der Speicherort. Dieselben Werte
/// wie in den Einstellungen. Beschriftungen sind kürzer als dort, der volle Text steht im Tooltip.
struct DesignInspector: View {
    let model: ConversionModel
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Group {
                if model.offers(.image) { image }
                if model.offers(.video) { video }
                if model.formats.contains(.m4a) { audio }
                if model.formats.contains(.pdf) || isMarkdown { document }
                if model.contains(.commaSeparatedText) || model.contains(.json) { table }
                if model.offers(.text) { textEncoding }
                saving
            }
            .disabled(model.isConverting)
            if !model.plannedFormats.isEmpty {
                let names = model.plannedFormats.map(\.name).joined(separator: ", ")
                Section {} footer: {
                    Text(loc("Geplant für Version 2: \(names)", "Planned for version 2: \(names)"))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var isMarkdown: Bool { model.contains(OutputFormat.markdown.type) }

    /// Beschriftung über der Auswahl: Nebeneinander würden lange Einträge in der schmalsten Spalte abgeschnitten.
    private func stacked(_ title: String, @ViewBuilder picker: (String) -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).accessibilityHidden(true)
            picker(title).labelsHidden().fixedSize()
        }
    }

    private var image: some View {
        Section(loc("Bild", "Image")) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(loc("Qualität (JPG, HEIC)", "Quality (JPG, HEIC)"))
                    Spacer(minLength: 8)
                    Text(verbatim: "\(Int((settings.options.imageQuality * 100).rounded())) %")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                // Sonst hält das Formular links vom Regler Platz für eine Beschriftung frei.
                Slider(value: $settings.options.imageQuality, in: 0.3...1) {
                    Text(loc("Qualität (JPG, HEIC)", "Quality (JPG, HEIC)"))
                }
                .labelsHidden()
            }
            Toggle(loc("Metadaten entfernen", "Remove metadata"), isOn: $settings.options.removesMetadata)
                .help(loc("Metadaten entfernen (EXIF, GPS)", "Remove metadata (EXIF, GPS)"))
            Toggle(loc("In sRGB umwandeln", "Convert to sRGB"), isOn: $settings.options.convertsToSRGB)
                .help(loc("Farben in sRGB umwandeln", "Convert colors to sRGB"))
        }
    }

    private var video: some View {
        Section(loc("Video", "Video")) {
            stacked(loc("Auflösung", "Resolution")) { title in
                Picker(title, selection: $settings.options.videoResolution) { ResolutionChoices() }
            }
            Toggle(loc("Metadaten entfernen", "Remove metadata"), isOn: $settings.options.removesVideoMetadata)
                .help(loc("Aufnahmeort, Gerät und Titel entfernen", "Remove location, device and title"))
        }
    }

    private var audio: some View {
        Section(loc("Audio", "Audio")) {
            Picker(loc("Qualität (M4A)", "Quality (M4A)"), selection: $settings.options.aacBitrate) { BitrateChoices() }
        }
    }

    private var document: some View {
        Section(loc("Dokument", "Document")) {
            if model.formats.contains(.pdf) {
                Picker(loc("Seitenformat", "Page size"), selection: $settings.options.pageSize) { PageSizeChoices() }
            }
            if isMarkdown {
                Toggle(loc("HTML mit Gestaltung", "HTML with styling"), isOn: $settings.options.htmlHasStyle)
                    .help(loc("Markdown → HTML mit Gestaltung (CSS)", "Markdown → HTML with styling (CSS)"))
            }
        }
    }

    private var table: some View {
        Section(loc("Tabelle", "Table")) {
            // Bei JSON stehen die Spaltennamen schon in den Daten.
            if model.contains(.commaSeparatedText) {
                Toggle(loc("Erste Zeile enthält Spaltennamen", "First row contains column names"),
                       isOn: $settings.options.firstRowIsHeader)
            }
            if model.contains(.json) {
                Toggle(loc("CSV für Excel", "CSV for European Excel"), isOn: $settings.options.csvForExcel)
                    .help(loc("Semikolon als Trennzeichen, Dezimalkomma", "Semicolon as separator, decimal comma"))
            }
        }
    }

    private var textEncoding: some View {
        Section(loc("Textkodierung", "Text encoding")) {
            stacked(loc("Zeilenenden", "Line endings")) { title in
                Picker(title, selection: $settings.options.lineEnding) { LineEndingChoices() }
            }
        }
    }

    private var saving: some View {
        Section(loc("Speichern", "Saving")) {
            let isPasted = model.file?.isPasted == true
            if isPasted {
                // Eingefügtes hat keinen eigenen Ordner, die Wahl des Speicherorts gilt dafür nicht.
                Text(loc("Eingefügtes landet immer im festen Ordner.", "Pasted content is always saved in the fixed folder."))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Picker(loc("Speicherort", "Save location"), selection: $settings.location) { LocationChoices() }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
            }
            if isPasted || settings.location == .fixedFolder {
                HStack {
                    Label { Text(verbatim: settings.fixedFolder?.lastPathComponent ?? loc("Nicht gewählt", "Not chosen")) }
                        icon: { Image(systemName: "folder") }
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(settings.fixedFolder?.path ?? "")
                    Spacer(minLength: 8)
                    Button(loc("Wählen …", "Choose…")) { model.saver.chooseFixedFolder() }.fixedSize()
                }
            }
        }
    }
}
