import Foundation

/// Liest und schreibt CSV nach RFC 4180, mit automatisch erkanntem Trennzeichen.
enum CSV {
    /// Reihenfolge bei Gleichstand: In „1,5;2,5“ ist das Komma ein Dezimalkomma.
    private static let delimiters = [UInt8(ascii: "\t"), UInt8(ascii: ";"), UInt8(ascii: ",")]
    private static let quote = UInt8(ascii: "\"")

    static func parse(_ text: String) throws -> [[String]] {
        var bytes = Array(text.utf8)
        if let named = namedDelimiter(bytes) {
            bytes.removeFirst(5)
            return try records(bytes, delimiter: named)
        }
        return try records(bytes, delimiter: detectDelimiter(bytes))
    }

    /// Excel schreibt auf Wunsch „sep=;“ in die erste Zeile.
    private static func namedDelimiter(_ bytes: [UInt8]) -> UInt8? {
        guard bytes.count >= 5, bytes.starts(with: Array("sep=".utf8)), bytes[4] != 10, bytes[4] != 13,
              bytes.count == 5 || bytes[5] == 10 || bytes[5] == 13 else { return nil }
        return bytes[4]
    }

    /// Das richtige Trennzeichen ergibt in den ersten Zeilen am häufigsten dieselbe Spaltenzahl.
    private static func detectDelimiter(_ bytes: [UInt8]) -> UInt8 {
        var best = (delimiter: UInt8(ascii: ","), share: 0.0)
        for delimiter in delimiters {
            guard let sample = try? records(bytes, delimiter: delimiter, limit: 50), !sample.isEmpty else { continue }
            let counts = Dictionary(grouping: sample.map(\.count).filter { $0 > 1 }) { $0 }.mapValues(\.count)
            let share = Double(counts.values.max() ?? 0) / Double(sample.count)
            if share > best.share { best = (delimiter, share) }
        }
        return best.delimiter
    }

    /// Leere Zeilen entfallen. Ein nie geschlossenes Anführungszeichen würde den Rest der Datei verschlucken und wirft.
    private static func records(_ bytes: [UInt8], delimiter: UInt8, limit: Int = .max) throws -> [[String]] {
        var result: [[String]] = [], record: [String] = [], field: [UInt8] = []
        var inQuotes = false, wasQuoted = false

        func endField() {
            record.append(String(decoding: field, as: UTF8.self))
            field.removeAll(keepingCapacity: true)
            wasQuoted = false
        }
        func endRecord() {
            if record.isEmpty, field.isEmpty, !wasQuoted { return }
            endField()
            result.append(record)
            record.removeAll()
        }

        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            let next = index + 1 < bytes.count ? bytes[index + 1] : nil
            if inQuotes {
                if byte != quote {
                    field.append(byte)
                } else if next == quote {
                    field.append(quote)
                    index += 1
                } else {
                    inQuotes = false
                }
            } else if byte == quote, field.isEmpty, !wasQuoted {
                inQuotes = true
                wasQuoted = true
            } else if byte == delimiter {
                endField()
            } else if byte == 10 || byte == 13 {
                if byte == 13, next == 10 { index += 1 }
                endRecord()
                if result.count >= limit { return result }
                if result.count.isMultiple(of: 1000) { try Task.checkCancellation() }
            } else {
                field.append(byte)
            }
            index += 1
        }
        guard !inQuotes else { throw ConversionError.unreadableSource }
        endRecord()
        return result
    }

    static func write(_ records: [[String]], delimiter: String = ",", lineEnd: String = "\n") -> String {
        records.map { record in
            // Eine einzelne leere Zelle wäre sonst eine leere Zeile.
            (record == [""] ? "\"\"" : record.map { quoted($0, delimiter) }.joined(separator: delimiter)) + lineEnd
        }.joined()
    }

    private static func quoted(_ field: String, _ delimiter: String) -> String {
        // Auch bei den anderen Trennzeichen, damit Programme das richtige sicher erkennen. Nur ein
        // Dezimalkomma stört neben Semikolons nicht.
        let special = field.utf8.contains {
            $0 == quote || $0 == 10 || $0 == 13 || (delimiters.contains($0) && !(delimiter == ";" && $0 == 0x2C))
        }
        return special ? "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : field
    }
}
