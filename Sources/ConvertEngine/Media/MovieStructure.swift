import Foundation

/// Aufbau einer MOV-/MP4-Datei, soweit AVFoundation ihn verschweigt: Tonspuren in unbekanntem Format und ein
/// abgeschnittenes Ende.
struct MovieStructure {
    private(set) var hasAudio = false
    private(set) var isTruncated = false

    /// `nil`, wenn die Datei nicht so aufgebaut ist.
    init?(_ url: URL) {
        guard let file = try? FileHandle(forReadingFrom: url), let end = try? file.seekToEnd() else { return nil }
        defer { try? file.close() }
        var position: UInt64 = 0, isMovie = false
        while position + 8 <= end {
            guard (try? file.seek(toOffset: position)) != nil, let head = try? file.read(upToCount: 16), head.count >= 8 else { break }
            let type = String(decoding: head.dropFirst(4).prefix(4), as: UTF8.self)
            var size = Self.number(head.prefix(4))
            if size == 1, head.count == 16 { size = Self.number(head.suffix(8)) }
            if size == 0 { size = end - position }
            // Erst eine bekannte Kennung am Anfang macht die Datei zum Film.
            if position == 0, !["ftyp", "moov", "mdat", "wide", "free", "skip"].contains(type) { return nil }
            guard size >= 8 else { break }
            if size > end - position {
                isTruncated = ["mdat", "moov"].contains(type)
                isMovie = isMovie || isTruncated
                break
            }
            if type == "moov", size < 512_000_000, (try? file.seek(toOffset: position)) != nil,
               let data = try? file.read(upToCount: Int(size)) {
                isMovie = true
                // hdlr: Größe, Kennung, Version (4), Vortyp (4), Typ der Spur.
                var start = data.startIndex
                while let found = data.range(of: Data("hdlr".utf8), in: start..<data.endIndex) {
                    start = found.upperBound
                    if data[start...].dropFirst(8).prefix(4) == Data("soun".utf8) { hasAudio = true }
                }
            }
            position += size
        }
        if !isMovie { return nil }
    }

    private static func number(_ bytes: Data) -> UInt64 { bytes.reduce(0) { $0 << 8 | UInt64($1) } }
}
