import ConvertEngine
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var model: ConversionModel
    @State private var isDropTarget = false

    var body: some View {
        Group {
            if model.items.isEmpty {
                EmptyState(isDropTarget: isDropTarget) { model.showOpenPanel() }
            } else {
                FileView(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if isDropTarget, !model.items.isEmpty {
                Rectangle().strokeBorder(Color.accentColor, lineWidth: 4)
            }
        }
        .overlay(alignment: .bottom) {
            if model.showsSaved {
                SavedToast(urls: model.saved, show: model.showInFinder) { model.showsSaved = false }
                    .padding(.bottom, model.isBatch ? 4 : 16)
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
        // Beim Wechsel der Sprache alles neu aufbauen.
        .id(model.settings.language)
    }
}

extension ConversionModel {
    /// Name der geöffneten Datei oder Anzahl der Dateien.
    var title: String {
        items.isEmpty ? AppIdentity.name
            : file?.url.lastPathComponent ?? loc("\(items.count) Dateien", "\(items.count) files")
    }

    /// Fehlgeschlagene und nicht unterstützte Dateien. Bei einer einzelnen Datei steht der Fehler im Dialog.
    var problems: String? {
        var parts: [String] = []
        let failed = items.count { if case .failed = $0.status { true } else { false } }
        if isBatch, failed > 0 { parts.append(loc("\(failed) fehlgeschlagen", "\(failed) failed")) }
        if unsupportedCount > 0 {
            parts.append(loc("\(unsupportedCount) nicht unterstützt", "\(unsupportedCount) not supported"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    func contains(_ type: UTType) -> Bool { items.contains { $0.file.type == type } }
    func offers(_ category: FormatCategory) -> Bool { formats.contains { $0.category == category } }

    /// Art und Größe, bei mehreren Dateien nur die Größe.
    var kindAndSize: String {
        guard !items.isEmpty else { return "" }
        let size = ByteCountFormatter.string(fromByteCount: items.reduce(0) { $0 + Int64($1.file.bytes) }, countStyle: .file)
        return [file?.type.localizedDescription, size].compactMap(\.self).joined(separator: " · ")
    }
}

/// Optionen, die für die geöffneten Dateien von Bedeutung sind.
struct FileOptions: View {
    let model: ConversionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.offers(.image) { ImageOptions(settings: model.settings) }
            if model.offers(.video) { VideoOptions(settings: model.settings) }
            if model.formats.contains(.m4a) { AudioOptions(settings: model.settings) }
            if model.formats.contains(.pdf) { DocumentOptions(settings: model.settings) }
            if model.contains(OutputFormat.markdown.type) { MarkdownOptions(settings: model.settings) }
            // Bei JSON stehen die Spaltennamen schon in den Daten.
            if model.contains(.commaSeparatedText) { TableOptions(settings: model.settings) }
            if model.contains(.json) { CSVOptions(settings: model.settings) }
            if model.offers(.text) { TextOptions(settings: model.settings) }
        }
    }

    static func areNeeded(for model: ConversionModel) -> Bool {
        model.formats.contains(.m4a) || [.image, .video, .document, .data, .text].contains(where: model.offers)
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
                Text(loc("Dateien hierher ziehen", "Drop files here")).font(.title2)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(for: model.items[0].file.type))
                    .resizable().frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: model.title).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(verbatim: details).font(.callout).foregroundStyle(.secondary)
                }
            }
            if model.isBatch { BatchList(items: model.items).listStyle(.bordered).frame(minHeight: 120) }
            // Bei der Textkodierung bleibt das Format gleich, deshalb eine eigene Zeile.
            VStack(alignment: .leading, spacing: 8) {
                buttons(loc("Umwandeln in:", "Convert to:")) { $0.category != .text }
                if !model.plannedFormats.isEmpty {
                    let names = model.plannedFormats.map(\.name).joined(separator: ", ")
                    Text(loc("Geplant für Version 2: \(names)", "Planned for version 2: \(names)"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            buttons(loc("Textkodierung ändern in:", "Change text encoding to:")) { $0.category == .text }
            if model.isConverting {
                HStack {
                    ProgressView(value: model.progress)
                    if model.isBatch {
                        Text(loc("\(model.finishedCount) von \(model.items.count)",
                                 "\(model.finishedCount) of \(model.items.count)")).monospacedDigit().fixedSize()
                    }
                    Button(loc("Abbrechen", "Cancel")) { model.cancel() }.keyboardShortcut(.cancelAction)
                }
            }
            if FileOptions.areNeeded(for: model) {
                DisclosureGroup(loc("Optionen", "Options")) {
                    FileOptions(model: model).padding(.top, 8)
                }
                .disabled(model.isConverting)
            }
            if !model.isBatch { Spacer(minLength: 0) }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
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
        [model.kindAndSize, model.problems].compactMap(\.self).joined(separator: " · ")
    }
}

/// Dateien eines Batches mit ihrem Stand.
struct BatchList: View {
    let items: [ConversionItem]

    var body: some View {
        ScrollViewReader { proxy in
            List(items) { item in
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(for: item.file.type)).resizable().frame(width: 20, height: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: item.file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        if case .failed(let reason) = item.status {
                            Text(verbatim: reason).font(.caption).foregroundStyle(.orange).lineLimit(3)
                        }
                    }
                    Spacer(minLength: 0)
                    status(item.status)
                }
                .help(item.file.url.path)
            }
            .onChange(of: items.first { $0.status == .working }?.id) { _, id in if let id { proxy.scrollTo(id) } }
        }
    }

    @ViewBuilder
    private func status(_ status: ConversionItem.Status) -> some View {
        switch status {
        case .waiting: EmptyView()
        case .working: ProgressView().controlSize(.small)
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                .accessibilityLabel(loc("Gespeichert", "Saved"))
        case .skipped:
            Text(loc("Schon im Zielformat", "Already in this format")).font(.caption).foregroundStyle(.secondary)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                .accessibilityLabel(loc("Fehlgeschlagen", "Failed"))
        }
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
    let urls: [URL]
    let show: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 1) {
                Text(loc("Fertig", "Done")).fontWeight(.medium)
                Text(verbatim: urls.count == 1 ? urls[0].lastPathComponent
                     : loc("\(urls.count) Dateien gespeichert", "\(urls.count) files saved"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Button(loc("Im Finder zeigen", "Show in Finder"), action: show)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
        .frame(maxWidth: 400)
        .task(id: urls) {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { close() }
        }
    }
}
