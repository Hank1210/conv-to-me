import Foundation
import UniformTypeIdentifiers

/// Kodierungen, in die Textdateien umgewandelt werden.
enum TextEncoding: String, CaseIterable {
    case utf8, utf16, windows1252, latin1

    var id: String { "text.\(rawValue)" }

    var name: String {
        switch self {
        case .utf8: "UTF-8"
        case .utf16: "UTF-16"
        case .windows1252: "Windows-1252"
        case .latin1: "ISO-8859-1"
        }
    }

    /// Dateityp und Endung bleiben, nur die Kodierung wechselt.
    func format(keeping type: UTType, _ fileExtension: String) -> OutputFormat {
        OutputFormat(id: id, category: .text, type: type, fileExtension: fileExtension, name: name)
    }

    /// Wirft, statt unbekannte Zeichen still durch „?“ zu ersetzen.
    func data(from text: String) throws -> Data {
        switch self {
        case .utf8: return Data(text.utf8)
        // Mit Kennung (BOM), sonst raten andere Programme die Bytefolge.
        case .utf16:
            guard let data = text.data(using: .utf16LittleEndian) else { throw ConversionError.encodingFailed }
            return Data([0xFF, 0xFE]) + data
        case .windows1252: return try singleByte(text, .windowsCP1252)
        case .latin1: return try singleByte(text, .isoLatin1)
        }
    }

    private func singleByte(_ text: String, _ encoding: String.Encoding) throws -> Data {
        // „ä“ kann aus zwei Zeichen bestehen (a + Punkte); diese Kodierungen kennen nur das zusammengesetzte.
        let composed = text.precomposedStringWithCanonicalMapping
        if let data = composed.data(using: encoding) { return data }
        let unknown = composed.first { String($0).data(using: encoding) == nil }
        throw ConversionError.notEncodable(character: unknown.map(String.init) ?? "?", encoding: name)
    }
}

/// Liest Text, ohne dass der Nutzer die Kodierung kennen muss.
enum TextDecoding {
    static func string(from data: Data) throws -> String {
        guard let text = decoded(data), !text.utf8.contains(0) else { throw ConversionError.unreadableSource }
        return text
    }

    private static func decoded(_ data: Data) -> String? {
        // UTF-32 vor UTF-16, weil dessen Kennung genauso beginnt.
        let marks: [([UInt8], String.Encoding, Int)] = [
            ([0xEF, 0xBB, 0xBF], .utf8, 1),
            ([0xFF, 0xFE, 0, 0], .utf32LittleEndian, 4), ([0, 0, 0xFE, 0xFF], .utf32BigEndian, 4),
            ([0xFF, 0xFE], .utf16LittleEndian, 2), ([0xFE, 0xFF], .utf16BigEndian, 2),
        ]
        for (mark, encoding, unit) in marks where data.starts(with: mark) {
            let body = Data(data.dropFirst(mark.count))
            return body.count.isMultiple(of: unit) ? String(data: body, encoding: encoding) : nil
        }
        if let encoding = utf16WithoutMark(data) { return String(data: data, encoding: encoding) }
        if let text = String(data: data, encoding: .utf8) { return text }
        return westernEuropean(data)
    }

    /// Westlicher Text in UTF-16 hat in jedem zweiten Byte eine Null, in anderen Kodierungen kommt sie nicht vor.
    private static func utf16WithoutMark(_ data: Data) -> String.Encoding? {
        guard data.count >= 2, data.count.isMultiple(of: 2) else { return nil }
        var zeros = [0, 0]
        let sample = data.prefix(4096)
        for (index, byte) in sample.enumerated() where byte == 0 { zeros[index % 2] += 1 }
        let many = sample.count / 4
        if zeros[1] > many, zeros[0] == 0 { return .utf16LittleEndian }
        if zeros[0] > many, zeros[1] == 0 { return .utf16BigEndian }
        return nil
    }

    /// Windows-1252 oder das alte Mac-Format, das Excel für Mac lange schrieb. Die richtige Kodierung ergibt mehr
    /// übliche Zeichen; im Zweifel gilt Windows-1252.
    private static func westernEuropean(_ data: Data) -> String? {
        let common = Set("äöüÄÖÜßéèêëáàâåæçíîïñóôøúùûœÉÀÇ€£§°²³µ–—„“”‚‘’…•«»©®™".unicodeScalars)
        let sample = Data(data.lazy.filter { $0 >= 0x80 }.prefix(20_000))
        let score = { (encoding: String.Encoding) in
            String(data: sample, encoding: encoding)?.unicodeScalars.filter(common.contains).count ?? -1
        }
        if score(.macOSRoman) > max(score(.windowsCP1252), 0) { return String(data: data, encoding: .macOSRoman) }
        // Windows-1252 lässt fünf Bytes unbelegt; ISO-8859-1 kennt jedes.
        return String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
    }
}

enum LineEndings {
    static func converted(_ text: String, to ending: ConversionOptions.LineEnding) -> String {
        guard ending != .keep else { return text }
        let new: [UInt8] = ending == .crlf ? [13, 10] : [10]
        var result: [UInt8] = []
        result.reserveCapacity(text.utf8.count)
        var afterReturn = false
        // Auf Bytes, weil Swift „\r\n“ als ein einziges Zeichen behandelt.
        for byte in text.utf8 {
            switch byte {
            case 13: result += new
            case 10: if !afterReturn { result += new }
            default: result.append(byte)
            }
            afterReturn = byte == 13
        }
        return String(decoding: result, as: UTF8.self)
    }
}
