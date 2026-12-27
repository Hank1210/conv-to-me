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
        .frame(minWidth: 460, minHeight: 320)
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
                Text(loc("Oder klicken zum Auswählen. ⌘V fügt ein Bild ein.",
                         "Or click to choose. ⌘V pastes an image.")).font(.callout)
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
            VStack(alignment: .leading, spacing: 10) {
                Text(loc("Umwandeln in:", "Convert to:"))
                HStack(spacing: 8) {
                    ForEach(Array(model.formats.enumerated()), id: \.element) { index, format in
                        FormatButton(format: format, number: index + 1, isPreferred: format == model.preferredFormat) {
                            model.convert(to: format)
                        }
                    }
                }
                .disabled(model.isConverting)
            }
            if model.isConverting {
                HStack {
                    ProgressView(value: model.progress)
                    Button(loc("Abbrechen", "Cancel")) { model.cancel() }.keyboardShortcut(.cancelAction)
                }
            }
            if model.formats.contains(where: { $0.category == .image }) {
                DisclosureGroup(loc("Optionen", "Options")) {
                    ImageOptions(settings: model.settings).padding(.top, 8)
                }
                .disabled(model.isConverting)
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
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
            Text(verbatim: format.fileExtension.uppercased()).frame(minWidth: 52)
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
