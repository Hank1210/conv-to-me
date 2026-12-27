import Foundation
import UniformTypeIdentifiers

/// Erkennt abgeschnittene Dateien, etwa nach einem abgebrochenen Download. ImageIO meldet das nur bei JPG, TIFF und
/// GIF; bei PNG, HEIC und BMP liefert es stillschweigend ein teilweise leeres Bild. Geprüft werden nur die
/// Längenangaben im Dateiaufbau. Im Zweifel gilt eine Datei als vollständig.
enum ImageCompleteness {
    static func isTruncated(_ url: URL, type: UTType) -> Bool {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
        let bytes = Bytes(data: data)
        if type.conforms(to: .png) { return isTruncatedPNG(bytes) }
        if type.conforms(to: .heic) || type.conforms(to: .heif) { return isTruncatedHEIF(bytes) }
        if type.conforms(to: .bmp) { return isTruncatedBMP(bytes) }
        // RIFF: Die Länge zählt ab Byte 8.
        if type.conforms(to: .webP) { return bytes.little(at: 4).map { $0 + 8 > bytes.count } ?? true }
        return false
    }

    /// Kette von Blöcken aus Länge, Name, Inhalt und Prüfsumme; der letzte heißt `IEND`.
    private static func isTruncatedPNG(_ bytes: Bytes) -> Bool {
        var offset = 8
        while let length = bytes.big(at: offset), let name = bytes.big(at: offset + 4) {
            offset += length + 12
            if offset > bytes.count { return true }
            if name == 0x4945_4E44 { return false }
        }
        return true
    }

    /// Kette von Boxen aus Länge und Name. Länge 0 reicht bis zum Dateiende, bei 1 folgt die Länge mit 64 Bit.
    private static func isTruncatedHEIF(_ bytes: Bytes) -> Bool {
        var offset = 0
        while offset < bytes.count {
            guard var length = bytes.big(at: offset) else { return true }
            if length == 0 { return false }
            if length == 1 {
                guard let high = bytes.big(at: offset + 8), let low = bytes.big(at: offset + 12) else { return true }
                guard high < 0x7FFF_FFFF else { return true }
                length = high << 32 | low
            }
            // Kleiner als der Kopf ist ungültig; ohne diese Prüfung käme die Schleife nicht voran.
            guard length >= 8, length <= bytes.count - offset else { return true }
            offset += length
        }
        return false
    }

    /// Nur unkomprimierte Bilder; deren Größe ergibt sich aus den Maßen.
    private static func isTruncatedBMP(_ bytes: Bytes) -> Bool {
        guard let start = bytes.little(at: 10), let header = bytes.little(at: 14), header >= 40,
              let width = bytes.little(at: 18), let rawHeight = bytes.little(at: 22),
              let planesAndDepth = bytes.little(at: 26), let compression = bytes.little(at: 30),
              compression == 0 || compression == 3 else { return false }
        // Eine negative Höhe bedeutet: von oben nach unten gespeichert.
        let height = Int(Int32(truncatingIfNeeded: rawHeight).magnitude)
        let rowBytes = (width * (planesAndDepth >> 16) + 31) / 32 * 4
        let (size, overflow) = rowBytes.multipliedReportingOverflow(by: height)
        return overflow || size > bytes.count - start
    }

    private struct Bytes {
        let data: Data
        var count: Int { data.count }

        func big(at offset: Int) -> Int? {
            guard offset >= 0, offset <= count - 4 else { return nil }
            return (0..<4).reduce(0) { $0 << 8 | Int(data[data.startIndex + offset + $1]) }
        }

        func little(at offset: Int) -> Int? {
            guard offset >= 0, offset <= count - 4 else { return nil }
            return (0..<4).reversed().reduce(0) { $0 << 8 | Int(data[data.startIndex + offset + $1]) }
        }
    }
}
