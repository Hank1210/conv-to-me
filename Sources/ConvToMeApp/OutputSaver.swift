import ConvertEngine
import Foundation

/// Legt fertige Dateien ab und besorgt dafür den Zugriff der Sandbox.
@MainActor
final class OutputSaver {
    private let settings: AppSettings
    private let folders: FolderAccess
    /// Antworten auf die Frage nach einem Ordner, gültig für einen Durchlauf.
    private var answers: [URL: URL] = [:]

    /// Eigene Antworten, sonst alles gemeinsam: für einen Finder-Dienst neben dem Fenster.
    convenience init(sharing other: OutputSaver) { self.init(settings: other.settings, folders: other.folders) }

    init(settings: AppSettings, folders: FolderAccess) {
        self.settings = settings
        self.folders = folders
    }

    /// Ordner für die Kopie. `nil` heißt: neben dem Original. Eingefügte Bilder und Texte haben keins und brauchen einen festen
    /// Ordner; fehlt er, fragt die App. Wirft `CancellationError`, wenn der Nutzer abbricht.
    func folder(isPasted: Bool) throws -> URL? {
        guard isPasted || settings.location == .fixedFolder else { return nil }
        if let folder = settings.fixedFolder, let end = folders.begin(folder) {
            end()
            return folder
        }
        guard let chosen = chooseFixedFolder() else { throw CancellationError() }
        return chosen
    }

    @discardableResult
    func chooseFixedFolder() -> URL? {
        let folder = folders.choose(suggestion: settings.fixedFolder, message: loc(
            "Wähle den Ordner, in dem Conv to me Dateien speichert.",
            "Choose the folder where Conv to me saves files."))
        if let folder { settings.fixedFolder = folder }
        return folder
    }

    /// Klärt vor der Umwandlung, wohin gespeichert werden darf. Nach einem langen Video käme die Frage zu spät: Wer dann
    /// abbricht, verlöre das Ergebnis. Fragt höchstens einmal je Ordner und wirft `CancellationError`, wenn der Nutzer
    /// abbricht.
    func prepare(_ files: [(source: URL, destination: URL)]) throws -> [URL] {
        answers = [:]
        // Aus `foto.heic` und `foto.png` wird beide Male `foto.jpg`; die zweite Datei braucht dann einen anderen Namen.
        var taken = Set<String>()
        for (source, destination) in files {
            let isFree = taken.insert(destination.path.lowercased()).inserted
                && !FileManager.default.fileExists(atPath: destination.path)
            let folder = destination.deletingLastPathComponent()
            if let end = folders.begin(folder) {
                end()
            } else if !isFree || !RelatedItem.isPossible(source: source, destination: destination) {
                _ = try ask(for: folder)
            }
        }
        return files.map { _, destination in
            // Wer einen anderen Ordner gewählt hat, bekommt dort alle Kopien, nicht nur die mit Namenskonflikt.
            guard let folder = answers[destination.deletingLastPathComponent()] else { return destination }
            return folder.appendingPathComponent(destination.lastPathComponent, isDirectory: false)
        }
    }

    /// Fragt nach der Freigabe und gibt den Ordner zurück, in den gespeichert wird.
    private func ask(for folder: URL) throws -> URL {
        if let known = answers[folder] { return known }
        guard let chosen = folders.choose(suggestion: folder, message: loc(
            "Damit Conv to me hier speichern kann, gib bitte den Ordner „\(folder.lastPathComponent)“ frei. Das ist nur einmal nötig.",
            "To save here, please allow access to the folder “\(folder.lastPathComponent)”. This is needed only once."))
        else { throw CancellationError() }
        // Wer hier einen anderen Ordner wählt, will offenbar dorthin speichern.
        let target = FolderAccess.covers(chosen, folder) ? folder : chosen
        guard let end = folders.begin(target) else { throw SaveError.noAccess(target) }
        end()
        answers[folder] = target
        return target
    }

    /// Erst die gemerkte Freigabe, dann als Nachbardatei ohne Rückfrage, zuletzt einmal nach dem Ordner fragen.
    func save(_ file: URL, to destination: URL, source: URL) async throws -> URL {
        let folder = destination.deletingLastPathComponent()
        if let end = folders.begin(folder) { return try await Self.write(file, to: destination, then: end) }

        if RelatedItem.isPossible(source: source, destination: destination),
           try await Task.detached(operation: { try RelatedItem.save(file, to: destination, source: source) }).value {
            return destination
        }

        let target = try ask(for: folder)
        guard let end = folders.begin(target) else { throw SaveError.noAccess(target) }
        return try await Self.write(
            file, to: target.appendingPathComponent(destination.lastPathComponent, isDirectory: false), then: end)
    }

    /// Kopieren kann bei großen Dateien dauern und läuft deshalb nicht im Hauptthread.
    private static func write(_ file: URL, to destination: URL, then end: () -> Void) async throws -> URL {
        defer { end() }
        return try await Task.detached { try OutputWriter.save(file, to: destination) }.value
    }
}

enum SaveError: Error {
    case noAccess(URL)
}

/// Fehlertexte für die Oberfläche.
enum ErrorText {
    static func converting(_ error: Error, file: String) -> String {
        switch error {
        case ConversionError.unreadableSource:
            loc("„\(file)“ ist beschädigt oder unvollständig.", "“\(file)” is damaged or incomplete.")
        case ConversionError.passwordProtected:
            loc("„\(file)“ ist mit einem Kennwort geschützt. Speichere sie zuerst ohne Kennwort.",
                "“\(file)” is password-protected. Save it without a password first.")
        case ConversionError.copyProtected:
            loc("„\(file)“ ist kopiergeschützt und lässt sich nicht umwandeln.",
                "“\(file)” is copy-protected and cannot be converted.")
        case ConversionError.noAudio:
            loc("„\(file)“ enthält keinen Ton.", "“\(file)” contains no audio.")
        case ConversionError.noVideo:
            loc("„\(file)“ enthält kein Video, nur Ton.", "“\(file)” contains no video, only audio.")
        case ConversionError.unsupportedAudio:
            loc("Das Tonformat in „\(file)“ kann macOS nicht lesen.", "macOS cannot read the audio format in “\(file)”.")
        case ConversionError.tooLong:
            loc("„\(file)“ ist zu lang für AIFF. Wähle WAV oder M4A.", "“\(file)” is too long for AIFF. Choose WAV or M4A.")
        case ConversionError.noTable:
            loc("„\(file)“ enthält keine Tabelle, die sich umwandeln lässt.",
                "“\(file)” contains no table that can be converted.")
        case ConversionError.notEncodable(let character, let encoding):
            loc("Das Zeichen „\(character)“ gibt es in \(encoding) nicht. Wähle stattdessen UTF-8.",
                "The character “\(character)” does not exist in \(encoding). Choose UTF-8 instead.")
        case SaveError.noAccess(let folder):
            loc("Conv to me darf nicht in „\(folder.lastPathComponent)“ speichern. In den Einstellungen (⌘,) kannst du einen festen Ordner wählen.",
                "Conv to me may not save in “\(folder.lastPathComponent)”. You can choose a fixed folder in the settings (⌘,).")
        case let error as POSIXError:
            loc("Speichern fehlgeschlagen: \(error.localizedDescription)", "Saving failed: \(error.localizedDescription)")
        default:
            loc("„\(file)“ ließ sich nicht umwandeln.", "“\(file)” could not be converted.")
        }
    }
}
