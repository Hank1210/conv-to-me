import ConvertEngine
import QuickLookThumbnailing
import SwiftUI
import ToMeKit

/// Vorschaubild der geöffneten Datei. macOS erzeugt es; gelingt das nicht, steht dort das Symbol des Dateityps.
struct FilePreview: View {
    let file: InputFile
    @Environment(\.displayScale) private var displayScale
    @State private var picture: NSImage?

    var body: some View {
        ZStack {
            if let picture {
                Image(nsImage: picture)
                    .resizable()
                    .scaledToFit()
                    // Kleine Bilder nicht unscharf vergrößern.
                    .frame(maxWidth: picture.size.width, maxHeight: picture.size.height)
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(for: file.type)).resizable().frame(width: 128, height: 128)
            }
        }
        .accessibilityElement()
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(loc("Vorschau von \(file.url.lastPathComponent)", "Preview of \(file.url.lastPathComponent)"))
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: file) {
            picture = nil
            let found = await Self.thumbnail(for: file, scale: displayScale)
            if !Task.isCancelled { picture = found }
        }
    }

    static func thumbnail(for file: InputFile, scale: CGFloat) async -> NSImage? {
        // HTML kann Bilder aus dem Netz einbinden; das Erzeugen der Vorschau soll nie etwas nachladen.
        guard file.type != .html else { return nil }
        let request = QLThumbnailGenerator.Request(fileAt: file.url, size: CGSize(width: 1000, height: 1000), scale: scale,
                                                   representationTypes: .thumbnail)
        // Eingefügtes hat keine Endung, an der macOS den Typ erkennen könnte.
        request.contentType = file.type
        return await withCheckedContinuation { continuation in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { found, _ in
                continuation.resume(returning: found?.nsImage)
            }
        }
    }
}

/// Schwebende Leiste: links die Zielformate zur Auswahl, rechts groß die Hauptaktion.
struct FormatBar: View {
    let model: ConversionModel

    var body: some View {
        ToMeFloatingBar {
            // Bei schmaler Arbeitsfläche und vielen Formaten untereinander.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) { choices; mainAction }
                VStack(spacing: 12) { choices; mainAction }
            }
            .disabled(model.isConverting)
        }
        .padding(.horizontal, ToMeTokens.spacing)
    }

    private var mainAction: some View {
        let format = model.selectedFormat?.name ?? ""
        return Button { model.convertSelected() } label: {
            Label(loc("Umwandeln", "Convert"), systemImage: "arrow.triangle.2.circlepath")
                .font(.title3.weight(.semibold))
        }
        .buttonStyle(MainActionStyle())
        .fixedSize()
        .keyboardShortcut(.return, modifiers: [])
        .help(loc("In \(format) umwandeln und als Kopie speichern (↩); das Original bleibt unverändert",
                  "Convert to \(format) and save as a copy (↩); the original stays unchanged"))
        .accessibilityLabel(loc("In \(format) umwandeln", "Convert to \(format)"))
    }

    private var choices: some View {
        VStack(spacing: ToMeTokens.spacing) {
            row(nil) { $0.category != .text }
            // Bei der Textkodierung bleibt das Format gleich, deshalb eine eigene Zeile.
            row(loc("Textkodierung ändern in:", "Change text encoding to:")) { $0.category == .text }
        }
    }

    @ViewBuilder private func row(_ title: String?, where belongs: (OutputFormat) -> Bool) -> some View {
        let group = model.formats.enumerated().filter { belongs($0.element) }
        if !group.isEmpty {
            VStack(spacing: 4) {
                if let title { Text(title).font(.caption).foregroundStyle(.secondary) }
                HStack(spacing: ToMeTokens.spacing) {
                    ForEach(group, id: \.element) { index, format in button(format, number: index + 1) }
                }
            }
        }
    }

    private func button(_ format: OutputFormat, number: Int) -> some View {
        let title = loc("Format \(format.name) wählen", "Choose format \(format.name)")
        let isSelected = format == model.selectedFormat
        return Button { model.select(format) } label: { Text(verbatim: format.name).frame(minWidth: 40) }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            // Eigene Fläche statt `tint`: Sie bleibt auch beim Umwandeln und in einem inaktiven Fenster weiß.
            .overlay {
                if isSelected {
                    ZStack {
                        Capsule().fill(Color(white: 0.6))
                        Capsule().fill(.white).padding(1)
                        Text(verbatim: format.name).foregroundStyle(.black)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .keyboardShortcut(number <= 5 ? KeyboardShortcut(KeyEquivalent(Character("\(number)"))) : nil)
            .help(number <= 5 ? "\(title) (⌘\(number))" : title)
            .accessibilityLabel(title)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Große blaue Hauptaktion. `borderedProminent` wird in inaktiven Fenstern grau, also gerade dann, wenn eine Datei aus dem
/// Finder hineingezogen wird.
private struct MainActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .frame(minHeight: 40)
            .background(.blue, in: Capsule())
            .overlay { Capsule().fill(.black.opacity(configuration.isPressed ? 0.2 : 0)) }
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// Linke Seite der Statusleiste: Speicherort, beim Umwandeln der Fortschritt mit Abbrechen, danach das Ergebnis.
struct DesignStatus: View {
    let model: ConversionModel

    var body: some View {
        if model.isConverting {
            ProgressView(value: model.progress).frame(width: 160)
                .accessibilityLabel(loc("Fortschritt", "Progress"))
            if model.isBatch {
                Text(loc("\(model.finishedCount) von \(model.items.count)", "\(model.finishedCount) of \(model.items.count)"))
                    .monospacedDigit()
            }
            Button(loc("Abbrechen", "Cancel")) { model.cancel() }
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)
                .help(loc("Umwandlung abbrechen (Esc)", "Cancel the conversion (Esc)"))
        } else if model.showsSaved {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
            if model.saved.count == 1 {
                let name = model.saved[0].lastPathComponent
                Text(loc("Gespeichert: \(name)", "Saved: \(name)")).truncationMode(.middle)
            } else {
                Text(loc("\(model.saved.count) gespeichert", "\(model.saved.count) saved")).fixedSize()
            }
            // Kurz, wenn daneben noch ein Hinweis Platz braucht.
            let title = loc("Im Finder zeigen", "Show in Finder")
            Button(model.isBatch ? loc("Zeigen", "Show") : title) { model.showInFinder() }
                .controlSize(.small)
                .fixedSize()
                .help(title)
                .accessibilityLabel(title)
        } else {
            Label { Text(verbatim: destination.text).truncationMode(.middle) } icon: { Image(systemName: "folder") }
                .help(destination.help)
        }
        if let problems = model.problems {
            Label { Text(verbatim: shortProblems ?? problems) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                .help(problems)
                // Bei wenig Platz kürzt sich der Speicherort oder Dateiname, nicht der Hinweis.
                .layoutPriority(1)
        }
    }

    /// Neben dem Ergebnis ist im kleinsten Fenster kein Platz für beide Hinweise; die Aufschlüsselung steht im Tooltip.
    private var shortProblems: String? {
        guard model.isBatch, model.failedCount > 0, model.unsupportedCount > 0 else { return nil }
        let count = model.failedCount + model.unsupportedCount
        return loc("\(count) nicht umgewandelt", "\(count) not converted")
    }

    /// Wohin die nächste Kopie kommt. Eingefügtes landet immer im festen Ordner.
    private var destination: (text: String, help: String) {
        let settings = model.settings
        guard settings.location == .fixedFolder || model.file?.isPasted == true else {
            return (loc("Speichert neben dem Original", "Saves next to the original"),
                    loc("Kopien landen im selben Ordner wie das Original.", "Copies are saved in the same folder as the original."))
        }
        guard let folder = settings.fixedFolder else {
            return (loc("Fragt nach dem Ordner", "Asks for the folder"),
                    loc("Es ist noch kein fester Ordner gewählt.", "No fixed folder has been chosen yet."))
        }
        return (loc("Speichert in „\(folder.lastPathComponent)“", "Saves in “\(folder.lastPathComponent)”"), folder.path)
    }
}
