import Foundation

/// WAV und AIFF nennen vorne die Länge ihrer Tondaten. Fehlt ein Teil davon, kürzt AVFoundation ohne Hinweis.
enum AudioFile {
    static func isTruncated(_ url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url), let end = try? file.seekToEnd() else { return false }
        defer { try? file.close() }
        guard (try? file.seek(toOffset: 0)) != nil, let head = try? file.read(upToCount: 12), head.count == 12 else { return false }
        let kind = text(head.prefix(4)), sound: String
        switch (kind, text(head.suffix(4))) {
        case ("RIFF", "WAVE"): sound = "data"
        case ("FORM", "AIFF"), ("FORM", "AIFC"): sound = "SSND"
        default: return false
        }
        var position: UInt64 = 12
        while position + 8 <= end {
            guard (try? file.seek(toOffset: position)) != nil, let chunk = try? file.read(upToCount: 8), chunk.count == 8 else { return false }
            let bytes = chunk.suffix(4), size = (kind == "RIFF" ? Array(bytes.reversed()) : Array(bytes)).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            if text(chunk.prefix(4)) == sound {
                // Aufnahmen ohne bekanntes Ende tragen hier den größten Wert ein; sie sind vollständig.
                return size < 0xFFFF_F000 && size > end - position - 8
            }
            position += 8 + size + size % 2
        }
        return false
    }

    private static func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }
}
