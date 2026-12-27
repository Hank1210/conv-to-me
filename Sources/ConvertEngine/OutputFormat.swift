import UniformTypeIdentifiers

public enum FormatCategory: String, Codable, Sendable {
    case image, video, audio, document, data, text
}

/// Ein Zielformat. Die `id` ist stabil und unabhängig vom Backend (z. B. `video.mp4.h264`), weil Einstellungen und
/// Finder-Dienste sie speichern. Zwei Formate mit gleicher `id` gelten als dasselbe.
public struct OutputFormat: Hashable, Identifiable, Sendable {
    public let id: String
    /// Bestimmt, welche Optionen die Oberfläche anbietet.
    public let category: FormatCategory
    public let type: UTType
    /// Ohne Punkt, z. B. `jpg`.
    public let fileExtension: String
    /// Beschriftung, in allen Sprachen gleich. Ohne Angabe die Endung in Großbuchstaben.
    public let name: String

    public init(id: String, category: FormatCategory, type: UTType, fileExtension: String, name: String? = nil) {
        self.id = id
        self.category = category
        self.type = type
        self.fileExtension = fileExtension
        self.name = name ?? fileExtension.uppercased()
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
