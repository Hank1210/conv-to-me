import ConvertEngine
import SwiftUI

struct ContentView: View {
    @Bindable var model: ConversionModel
    @State private var isDropTarget = false

    var body: some View {
        Group {
            if let file = model.file {
                FileView(model: model, file: file)
            } else {
                EmptyState(isDropTarget: isDropTarget) { model.showOpenPanel() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minWidth: 500, minHeight: 360)
        .overlay {
            if isDropTarget, model.file != nil {
                Rectangle().strokeBorder(Color.accentColor, lineWidth: 4)
            }
        }
        .overlay(alignment: .bottom) {
            if model.showsSaved, let url = model.lastSaved {
                SavedToast(url: url, show: model.showInFinder) { model.showsSaved = false }
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.showsSaved)
        .contentShape(Rectangle())
        .onDrop(of: FileDrop.types, isTargeted: $isDropTarget) { FileDrop.handle($0, model: model) }
        .alert(model.message ?? "", isPresented: Binding(get: { model.message != nil },
                                                        set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        }
    }
}

/// Großes Ablagefeld, solange nichts geöffnet ist.
private struct EmptyState: View {
    let isDropTarget: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 48, weight: .light))
                Text(loc("Datei hierher ziehen", "Drop a file here")).font(.title2)
                Text(loc("Oder klicken zum Auswählen. ⌘V fügt Bilder und Text ein.",
                         "Or click to choose. ⌘V pastes images and text.")).font(.callout)
            }
            .foregroundStyle(isDropTarget ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(isDropTarget ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary),
                                  style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(24)
    }
}

private struct FileView: View {
    let model: ConversionModel
    let file: InputFile

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(for: file.type)).resizable().frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: file.url.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(verbatim: details).font(.callout).foregroundStyle(.secondary)
                }
            }
            // Bei der Textkodierung bleibt das Format gleich, deshalb eine eigene Zeile.
            buttons(loc("Umwandeln in:", "Convert to:")) { $0.category != .text }
            buttons(loc("Textkodierung ändern in:", "Change text encoding to:")) { $0.category == .text }
            if model.isConverting {
                HStack {
                    ProgressView(value: model.progress)
                    Button(loc("Abbrechen", "Cancel")) { model.cancel() }.keyboardShortcut(.cancelAction)
                }
            }
            if hasOptions {
                DisclosureGroup(loc("Optionen", "Options")) {
                    VStack(alignment: .leading, spacing: 8) {
                        if offers(.image) { ImageOptions(settings: model.settings) }
                        if offers(.video) { VideoOptions(settings: model.settings) }
                        if model.formats.contains(.m4a) { AudioOptions(settings: model.settings) }
                        if model.formats.contains(.pdf) { DocumentOptions(settings: model.settings) }
                        if file.type == OutputFormat.markdown.type { MarkdownOptions(settings: model.settings) }
                        // Bei JSON stehen die Spaltennamen schon in den Daten.
                        if file.type == .commaSeparatedText { TableOptions(settings: model.settings) }
                        if file.type == .json { CSVOptions(settings: model.settings) }
                        if offers(.text) { TextOptions(settings: model.settings) }
                    }
                    .padding(.top, 8)
                }
                .disabled(model.isConverting)
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func offers(_ category: FormatCategory) -> Bool { model.formats.contains { $0.category == category } }
    private var hasOptions: Bool {
        offers(.image) || offers(.video) || model.formats.contains(.m4a) || offers(.document) || offers(.data) || offers(.text)
    }

    @ViewBuilder
    private func buttons(_ title: String, where belongs: (OutputFormat) -> Bool) -> some View {
        let group = model.formats.enumerated().filter { belongs($0.element) }
        if !group.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                HStack(spacing: 8) {
                    ForEach(group, id: \.element) { index, format in
                        FormatButton(format: format, number: index + 1, isPreferred: format == model.preferredFormat) {
                            model.convert(to: format)
                        }
                    }
                }
                .disabled(model.isConverting)
            }
        }
    }

    private var details: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(file.bytes), countStyle: .file)
        return [file.type.localizedDescription, size].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct FormatButton: View {
    let format: OutputFormat
    let number: Int
    let isPreferred: Bool
    let action: () -> Void

    var body: some View {
        let button = Button(action: action) {
            Text(verbatim: format.name).frame(minWidth: 52)
        }
        .controlSize(.large)
        .help(number <= 5 ? "⌘\(number)" : "")
        Group {
            if isPreferred { button.buttonStyle(.borderedProminent) } else { button.buttonStyle(.bordered) }
        }
        .keyboardShortcut(number <= 5 ? KeyboardShortcut(KeyEquivalent(Character("\(number)"))) : nil)
    }
}

/// Bildoptionen; im Fenster und in den Einstellungen dieselben.
struct ImageOptions: View {
    @Bindable var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(loc("Qualität (JPG, HEIC):", "Quality (JPG, HEIC):"))
                Slider(value: $settings.options.imageQuality, in: 0.3...1)
                Text(verbatim: "\(Int((settings.options.imageQuality * 100).rounded())) %")
                    .monospacedDigit().frame(width: 48, alignment: .trailing)
            }
            Toggle(loc("Metadaten entfernen (EXIF, GPS)", "Remove metadata (EXIF, GPS)"),
                   isOn: $settings.options.removesMetadata)
            Toggle(loc("Farben in sRGB umwandeln", "Convert colors to sRGB"), isOn: $settings.options.convertsToSRGB)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct VideoOptions: View {
    @Bindable var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(loc("Auflösung:", "Resolution:"), selection: $settings.options.videoResolution) {
                Text(loc("Wie Original", "Same as original")).tag(ConversionOptions.VideoResolution.original)
                Text(loc("Höchstens 1080p", "Up to 1080p")).tag(ConversionOptions.VideoResolution.p1080)
                Text(loc("Höchstens 720p", "Up to 720p")).tag(ConversionOptions.VideoResolution.p720)
            }
            .fixedSize()
            Toggle(loc("Aufnahmeort, Gerät und Titel entfernen", "Remove location, device and title"),
                   isOn: $settings.options.removesVideoMetadata)
        }
    }
}

struct AudioOptions: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Picker(loc("Tonqualität (M4A):", "Audio quality (M4A):"), selection: $settings.options.aacBitrate) {
            ForEach([128, 192, 256], id: \.self) { Text(verbatim: "\($0) kbit/s").tag($0) }
        }
        .fixedSize()
    }
}

struct DocumentOptions: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Picker(loc("Seitenformat:", "Page size:"), selection: $settings.options.pageSize) {
            Text(verbatim: "A4").tag(ConversionOptions.PageSize.a4)
            Text(verbatim: "US Letter").tag(ConversionOptions.PageSize.letter)
        }
        .fixedSize()
    }
}

struct MarkdownOptions: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Toggle(loc("Markdown → HTML mit Gestaltung (CSS)", "Markdown → HTML with styling (CSS)"),
               isOn: $settings.options.htmlHasStyle)
    }
}

struct TableOptions: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Toggle(loc("Erste Zeile enthält Spaltennamen", "First row contains column names"),
               isOn: $settings.options.firstRowIsHeader)
    }
}

struct CSVOptions: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Toggle(loc("CSV für Excel (Semikolon, Dezimalkomma)", "CSV for European Excel (semicolon, decimal comma)"),
               isOn: $settings.options.csvForExcel)
    }
}

struct TextOptions: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Picker(loc("Zeilenenden (Textkodierung):", "Line endings (text encoding):"),
               selection: $settings.options.lineEnding) {
            Text(loc("Unverändert", "Unchanged")).tag(ConversionOptions.LineEnding.keep)
            Text(verbatim: "LF (Mac, Linux)").tag(ConversionOptions.LineEnding.lf)
            Text(verbatim: "CRLF (Windows)").tag(ConversionOptions.LineEnding.crlf)
        }
        .fixedSize()
    }
}

private struct SavedToast: View {
    let url: URL
    let show: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 1) {
                Text(loc("Fertig", "Done")).fontWeight(.medium)
                Text(verbatim: url.lastPathComponent)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Button(loc("Im Finder zeigen", "Show in Finder"), action: show)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
        .frame(maxWidth: 400)
        .task(id: url) {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { close() }
        }
    }
}
