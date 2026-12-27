import Foundation
import UniformTypeIdentifiers

/// Bildet die Dateinamen der Kopien.
public enum OutputNaming {
    /// `foto.heic` → `foto.jpg`. Nur bekannte Endungen fallen weg: `Bericht.2024` wird zu `Bericht.2024.pdf`.
    public static func fileName(for original: String, format: OutputFormat) -> String {
        let name = original as NSString
        let type = UTType(filenameExtension: name.pathExtension)
        let isKnown = type.map { !$0.isDynamic } ?? false
        return "\(isKnown ? name.deletingPathExtension : original).\(format.fileExtension)"
    }

    /// 0 lässt den Namen unverändert, 1 ergibt `name-1.jpg`.
    static func numbered(_ url: URL, _ number: Int) -> URL {
        guard number > 0 else { return url }
        let ext = url.pathExtension
        let name = "\(url.deletingPathExtension().lastPathComponent)-\(number)"
        return url.deletingLastPathComponent()
            .appendingPathComponent(ext.isEmpty ? name : "\(name).\(ext)", isDirectory: false)
    }
}
