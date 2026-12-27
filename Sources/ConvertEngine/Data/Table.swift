import Foundation

/// Gemeinsame Zwischenform für CSV, JSON und Markdown. Alle Zellen sind Text: „01067“ und „1,50“ bleiben, wie sie sind.
struct Table: Equatable {
    /// `nil`, wenn es keine Spaltennamen gibt.
    let header: [String]?
    /// Alle Zeilen sind gleich lang wie `header`.
    let rows: [[String]]

    private init(header: [String]?, rows: [[String]]) {
        self.header = header
        self.rows = rows
    }

    init(records: [[String]], firstRowIsHeader: Bool) throws {
        guard let width = records.map(\.count).max(), width > 0 else { throw ConversionError.noTable }
        let filled = records.map { $0 + Array(repeating: "", count: width - $0.count) }
        self.init(header: firstRowIsHeader ? filled[0] : nil,
                  rows: firstRowIsHeader ? Array(filled.dropFirst()) : filled)
    }

    /// Eine Liste von Objekten, Listen oder einfachen Werten; ein einzelnes Objekt wird zu einer Zeile.
    init(json: JSONValue, firstRowIsHeader: Bool, decimalComma: Bool = false) throws {
        let items: [JSONValue]
        switch json {
        case .array(let values): items = values
        case .object: items = [json]
        default: throw ConversionError.noTable
        }

        /// Verschachteltes bleibt als JSON in der Zelle, damit nichts verloren geht.
        func cell(_ value: JSONValue) -> String {
            switch value {
            case .string(let string): string
            case .number(let digits) where decimalComma: digits.replacingOccurrences(of: ".", with: ",")
            case .null: ""
            default: value.text
            }
        }

        let objects = items.compactMap { if case .object(let members) = $0 { members } else { nil } }
        let lists = items.compactMap { if case .array(let values) = $0 { values } else { nil } }
        if !objects.isEmpty, objects.count == items.count {
            // Spalten in der Reihenfolge, in der sie zum ersten Mal vorkommen.
            var columns: [String: Int] = [:], names: [String] = []
            for member in objects.joined() where columns[member.key] == nil {
                columns[member.key] = names.count
                names.append(member.key)
            }
            guard !names.isEmpty else { throw ConversionError.noTable }
            self.init(header: names, rows: objects.map { members in
                var row = Array(repeating: "", count: names.count)
                for member in members { row[columns[member.key]!] = cell(member.value) }
                return row
            })
        } else if !lists.isEmpty, lists.count == items.count {
            try self.init(records: lists.map { $0.map(cell) }, firstRowIsHeader: firstRowIsHeader)
        } else if !items.isEmpty, objects.isEmpty, lists.isEmpty {
            self.init(header: ["value"], rows: items.map { [cell($0)] })
        } else {
            throw ConversionError.noTable
        }
    }

    /// Leere und doppelte Spaltennamen würden in JSON Werte überschreiben.
    private static func uniqueNames(_ names: [String]) -> [String] {
        var used = Set(names), seen = Set<String>()
        return names.enumerated().map { index, name in
            let base = name.isEmpty ? "column\(index + 1)" : name
            if !name.isEmpty, seen.insert(name).inserted { return name }
            var candidate = base, number = 2
            while !used.insert(candidate).inserted {
                candidate = "\(base)_\(number)"
                number += 1
            }
            return candidate
        }
    }

    // MARK: Ausgabe

    /// Mit Spaltennamen eine Liste von Objekten, sonst eine Liste von Listen.
    var json: String {
        guard !rows.isEmpty else { return "[]\n" }
        let keys = header.map(Self.uniqueNames)?.map(JSONValue.quoted)
        let lines = rows.map { row in
            guard let keys else { return "  [" + row.map(JSONValue.quoted).joined(separator: ", ") + "]" }
            return "  {\n" + zip(keys, row).map { "    \($0): \(JSONValue.quoted($1))" }.joined(separator: ",\n") + "\n  }"
        }
        return "[\n" + lines.joined(separator: ",\n") + "\n]\n"
    }

    var csv: String { CSV.write(records) }

    /// Ohne die Kennung (BOM) hält Excel UTF-8 für Windows-1252 und zerstört Umlaute.
    var excelCSV: String { "\u{FEFF}" + CSV.write(records, delimiter: ";", lineEnd: "\r\n") }

    private var records: [[String]] { (header.map { [$0] } ?? []) + rows }

    /// GitHub Flavored Markdown verlangt eine Kopfzeile; ohne Spaltennamen bleibt sie leer.
    var markdown: String {
        let width = header?.count ?? rows[0].count
        let line = { (cells: [String]) in "| " + cells.joined(separator: " | ") + " |" }
        let lines = [line((header ?? Array(repeating: "", count: width)).map(Self.escaped)),
                     line(Array(repeating: "---", count: width))]
            + rows.map { line($0.map(Self.escaped)) }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Zeichen mit Bedeutung in Markdown werden entwertet, damit die Zelle so aussieht wie in der Quelle.
    private static func escaped(_ cell: String) -> String {
        let scalars = Array(LineEndings.converted(cell, to: .lf).unicodeScalars)
        var result = String.UnicodeScalarView()
        for (index, scalar) in scalars.enumerated() {
            switch scalar {
            case "\n": result.append(contentsOf: "<br>".unicodeScalars)
            case "\\", "`", "*", "<", "[", "|", "~":
                result.append("\\")
                result.append(scalar)
            case "_":
                // Innerhalb von Wörtern und Adressen hat „_“ keine Bedeutung.
                let isInside = index > 0 && index + 1 < scalars.count
                    && scalars[index - 1].properties.isAlphabetic && scalars[index + 1].properties.isAlphabetic
                if !isInside { result.append("\\") }
                result.append(scalar)
            default: result.append(scalar)
            }
        }
        return String(result)
    }
}
