import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Erkennt den Typ einer Datei am Inhalt, damit falsch benannte Dateien richtig behandelt werden.
public enum InputType {
    /// `nil` bei Ordnern, unlesbaren Dateien und Dateien, die sich nur als Bild ausgeben.
    public static func detect(_ url: URL) -> UTType? {
        guard let values = try? url.resourceValues(forKeys: [.contentTypeKey, .isRegularFileKey]),
              values.isRegularFile == true else { return nil }
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0,
           let identifier = CGImageSourceGetType(source) as String?, let type = UTType(identifier) {
            return type
        }
        // Für alles andere bleibt vorerst die Endung.
        guard let named = values.contentType, !named.conforms(to: .image) else { return nil }
        return named
    }
}
