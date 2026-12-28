import ConvertEngine
import Foundation
import Observation
import UniformTypeIdentifiers

enum SaveLocation: String, Codable, CaseIterable {
    case besideOriginal, fixedFolder
}

/// Einstellungen. Jede Änderung wird sofort gemerkt und gilt auch nach dem Neustart.
@MainActor @Observable
final class AppSettings {
    var options = ConversionOptions() { didSet { store(options, .options) } }
    var location = SaveLocation.besideOriginal { didSet { store(location, .location) } }
    var fixedFolder: URL? { didSet { store(fixedFolder, .fixedFolder) } }
    /// Mitteilung, wenn ein Finder-Dienst fertig ist.
    var notifiesWhenDone = true { didSet { store(notifiesWhenDone, .notifiesWhenDone) } }
    /// Gewählte Sprache der Oberfläche; `nil` folgt dem System.
    var language: AppLanguage? { didSet { LanguageStore(defaults: defaults).choose(language) } }
    /// Zuletzt gewähltes Zielformat je Eingangstyp, beides als Kennung.
    private var lastFormats: [String: String] = [:] { didSet { store(lastFormats, .lastFormats) } }

    // Einzeln gespeichert: Kommt später etwas hinzu, bleiben die übrigen Einstellungen lesbar.
    private enum Key: String { case options, location, fixedFolder, notifiesWhenDone, lastFormats }
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let languages = LanguageStore(defaults: defaults)
        languages.apply()
        language = languages.choice
        options = load(.options) ?? options
        location = load(.location) ?? location
        fixedFolder = load(.fixedFolder)
        notifiesWhenDone = load(.notifiesWhenDone) ?? notifiesWhenDone
        lastFormats = load(.lastFormats) ?? lastFormats
    }

    func lastFormat(for input: UTType) -> String? { lastFormats[input.identifier] }
    func remember(_ format: OutputFormat, for input: UTType) { lastFormats[input.identifier] = format.id }

    private func store<T: Encodable>(_ value: T, _ key: Key) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key.rawValue)
    }

    private func load<T: Decodable>(_ key: Key) -> T? {
        defaults.data(forKey: key.rawValue).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}
