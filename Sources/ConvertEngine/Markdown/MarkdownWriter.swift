import Foundation

/// Schreibt GitHub Flavored Markdown.
enum MarkdownWriter {
    static func markdown(_ blocks: [MarkupBlock]) throws -> String {
        let lines = try self.lines(blocks)
        return lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
    }

    // MARK: Blöcke

    private static func lines(_ blocks: [MarkupBlock], isTight: Bool = false) throws -> [String] {
        var result: [String] = []
        // Zwei Listen hintereinander gälten sonst als eine; ein anderes Zeichen trennt sie.
        var previous: (isOrdered: Bool, usesOther: Bool)?
        for block in blocks {
            try Task.checkCancellation()
            var list: (isOrdered: Bool, usesOther: Bool)?
            var part: [String]
            switch block {
            case .heading(let level, let pieces):
                var text = InlineMarkdown.text(pieces.map { $0 == .lineBreak ? .text(" ", InlineStyle()) : $0 })
                // Rauten am Ende gehören sonst zur Auszeichnung.
                if text.hasSuffix("#"), !text.hasSuffix("\\#") { text = String(text.dropLast()) + "\\#" }
                part = [String(repeating: "#", count: level) + " " + text]
            case .paragraph(let pieces): part = InlineMarkdown.text(pieces).components(separatedBy: "\n")
            case .code(let text, let language):
                let fence = String(repeating: "`", count: max(3, InlineMarkdown.longestRun(of: "`", in: text) + 1))
                part = [fence + (language ?? "").filter { !$0.isWhitespace && $0 != "`" }] + text.components(separatedBy: "\n") + [fence]
            case .quote(let blocks): part = try lines(blocks).map { $0.isEmpty ? ">" : "> " + $0 }
            case .list(let start, let items):
                let usesOther = previous.map { $0.isOrdered == (start != nil) && !$0.usesOther } ?? false
                list = (start != nil, usesOther)
                part = try self.list(start, items, usesOther: usesOther)
            case .table(let rows): part = try table(rows)
            case .rule: part = ["---"]
            }
            previous = list
            guard !part.isEmpty else { continue }
            if !result.isEmpty, !isTight { result.append("") }
            result += part
        }
        return result
    }

    private static func list(_ start: Int?, _ items: [MarkupBlock.Item], usesOther: Bool) throws -> [String] {
        // Dicht gesetzt, wenn jeder Punkt nur aus Text und Unterlisten besteht.
        let isTight = items.allSatisfy { item in
            item.blocks.enumerated().allSatisfy { index, block in
                switch block {
                case .paragraph: index == 0
                // Eine Zählung, die nicht bei 1 beginnt, kann einen Absatz nur nach einer Leerzeile beenden.
                case .list(let start, _): start == nil || start == 1 || index == 0
                default: false
                }
            }
        }
        var result: [String] = []
        for (index, item) in items.enumerated() {
            let marker = start.map { "\($0 + index)" + (usesOther ? ")" : ".") } ?? (usesOther ? "*" : "-")
            let indent = String(repeating: " ", count: marker.count + 1)
            var blocks = item.blocks, checkbox = ""
            if case .paragraph(var pieces)? = blocks.first, case .text(let text, let style)? = pieces.first,
               let box = text.first, let mark = ["☐": "[ ] ", "☑": "[x] ", "☒": "[x] "][box], text.dropFirst().first?.isWhitespace == true {
                checkbox = mark
                pieces[0] = .text(String(text.dropFirst().drop(while: \.isWhitespace)), style)
                blocks[0] = .paragraph(pieces)
            }
            var lines = try self.lines(blocks, isTight: isTight)
            if lines.isEmpty { lines = [""] }
            if index > 0, !isTight { result.append("") }
            result.append((marker + " " + checkbox + lines[0]).trimmingCharacters(in: .whitespaces))
            result += lines.dropFirst().map { $0.isEmpty ? "" : indent + $0 }
        }
        return result
    }

    private static func table(_ rows: [[MarkupBlock.Cell]]) throws -> [String] {
        let cells = rows.joined()
        let isNested = cells.contains { $0.blocks.contains { if case .table = $0 { true } else { false } } }
        // Ein Rahmen um Inhalt ist keine Tabelle; Tabellen in Tabellen kennt Markdown nicht.
        if isNested || cells.count == 1 { return try lines(cells.flatMap(\.blocks)) }

        // Die Kopfzeile ist in Markdown immer fett.
        var rows = rows
        func isBold(_ piece: InlinePiece) -> Bool {
            if case .text(let text, let style) = piece { style.isBold || text.allSatisfy(\.isWhitespace) } else { true }
        }
        let header = rows[0].map { Inline.pieces(of: $0.blocks) }
        if header.joined().allSatisfy(isBold) {
            for (index, pieces) in header.enumerated() {
                rows[0][index].blocks = [.paragraph(pieces.map { piece in
                    guard case .text(let text, var style) = piece else { return piece }
                    style.isBold = false
                    return .text(text, style)
                })]
            }
        }

        // Verbundene Zellen kennt Markdown nicht: Der Inhalt steht in der ersten, der Rest bleibt leer.
        var grid = Array(repeating: [Int: String](), count: rows.count), alignments: [Int: String] = [:]
        for (row, cells) in rows.enumerated() {
            var column = 0
            for cell in cells {
                while grid[row][column] != nil { column += 1 }
                let text = InlineMarkdown.text(Inline.pieces(of: cell.blocks))
                    .replacingOccurrences(of: "\\\n", with: "<br>").replacingOccurrences(of: "\n", with: " ")
                    .replacingOccurrences(of: "|", with: "\\|")
                for down in row..<min(row + cell.rowSpan, rows.count) {
                    for right in column..<(column + cell.columnSpan) { grid[down][right] = "" }
                }
                grid[row][column] = text
                if alignments[column] == nil, let alignment = cell.alignment { alignments[column] = alignment }
                column += cell.columnSpan
            }
        }
        let width = (grid.compactMap { $0.keys.max() }.max() ?? 0) + 1
        func line(_ cells: [String]) -> String { "| " + cells.joined(separator: " | ") + " |" }
        let lines = grid.map { row in line((0..<width).map { row[$0] ?? "" }) }
        let separator = line((0..<width).map { ["left": ":---", "center": ":---:", "right": "---:"][alignments[$0] ?? ""] ?? "---" })
        return [lines[0], separator] + lines.dropFirst()
    }
}

/// Fließtext in Markdown. Das Ergebnis wird wieder eingelesen und verglichen; stimmt es nicht überein, etwa bei Fett
/// mitten im Wort, folgt eine Schreibweise, die eindeutig ist.
enum InlineMarkdown {
    private enum Mark: Hashable {
        case link(String), bold, italic, strike, superscript, `subscript`
    }

    private enum Mode: CaseIterable {
        case stars, underscores, tags, everythingEscaped
    }

    private static let risky = CharacterSet(charactersIn: "*_`~[]<>\\&#|\n")
    private static let lineStarts = CharacterSet(charactersIn: "+-=0123456789:")

    static func text(_ pieces: [InlinePiece]) -> String {
        let pieces = prepared(pieces)
        var result = ""
        for mode in Mode.allCases {
            result = write(pieces, mode)
            guard result.unicodeScalars.contains(where: risky.contains) || result.unicodeScalars.first.map(lineStarts.contains) == true
            else { return result }
            if let read = try? HTMLTree.parse(MarkdownRenderer.html(result, linksAddresses: false)),
               case let blocks = MarkupBlock.blocks(of: read), blocks.count <= 1 {
                if case .paragraph(let found)? = blocks.first, signature(prepared(found)) == signature(pieces) { return result }
            }
        }
        return result
    }

    static func longestRun(of character: Character, in text: String) -> Int {
        var longest = 0, current = 0
        for next in text {
            current = next == character ? current + 1 : 0
            longest = max(longest, current)
        }
        return longest
    }

    /// Zum Vergleich: jedes Zeichen mit seinem Format. Bei Leerzeichen spielt es keine Rolle.
    static func signature(_ pieces: [InlinePiece]) -> [InlinePiece] {
        pieces.flatMap { piece -> [InlinePiece] in
            guard case .text(let text, let style) = piece else { return [piece] }
            return text.map { .text(String($0), $0.isWhitespace && !style.isCode ? InlineStyle() : style) }
        }
    }

    // MARK: Vorbereiten

    /// Nur Formate, die Markdown kennt. Leerzeichen am Rand eines Formats gehören nach außen, sonst gilt es nicht.
    static func prepared(_ pieces: [InlinePiece]) -> [InlinePiece] {
        var parts: [InlinePiece] = []
        for piece in Inline.collapsed(pieces) {
            switch piece {
            case .lineBreak: parts.append(piece)
            case .image(let source, let alternative, _, var style):
                style = known(style)
                (style.isCode, style.script) = (false, 0)
                let isEmbedded = source.lowercased().hasPrefix("data:")
                parts.append(.image(source: isEmbedded ? "" : address(source),
                                    alternative: alternative.isEmpty ? "Bild" : alternative, width: nil, style))
            case .text(let text, var style):
                style = known(style)
                guard !style.isCode else { parts.append(.text(text, style)); continue }
                let start = text.prefix(while: \.isWhitespace)
                let end = start.count == text.count ? "" : String(text.reversed().prefix(while: \.isWhitespace).reversed())
                let middle = text.dropFirst(start.count).dropLast(end.count)
                for part in [String(start), String(middle), end] where !part.isEmpty { parts.append(.text(part, style)) }
            }
        }
        // Leerraum behält nur Formate, die davor und danach gelten.
        func style(at index: Int) -> InlineStyle? {
            guard parts.indices.contains(index) else { return nil }
            switch parts[index] {
            case .text(let text, let style): return text.allSatisfy(\.isWhitespace) && !style.isCode ? nil : style
            case .image(_, _, _, let style): return style
            case .lineBreak: return InlineStyle()
            }
        }
        for index in parts.indices {
            guard case .text(let text, let own) = parts[index], !own.isCode, text.allSatisfy(\.isWhitespace) else { continue }
            var before = index - 1, after = index + 1
            while before >= 0, style(at: before) == nil { before -= 1 }
            while after < parts.count, style(at: after) == nil { after += 1 }
            let left = style(at: before) ?? InlineStyle(), right = style(at: after) ?? InlineStyle()
            var both = InlineStyle()
            both.isBold = left.isBold && right.isBold
            both.isItalic = left.isItalic && right.isItalic
            both.isStruck = left.isStruck && right.isStruck
            both.link = left.link == right.link ? left.link : nil
            parts[index] = .text(text, both)
        }
        return parts.reduce(into: []) { result, piece in
            if case .text(let text, let style) = piece, case .text(let before, style)? = result.last {
                result[result.count - 1] = .text(before + text, style)
            } else {
                result.append(piece)
            }
        }
    }

    private static func known(_ style: InlineStyle) -> InlineStyle {
        var style = style
        style.isUnderlined = false
        style.script = style.script.signum()
        style.link = style.link.map(address)
        return style
    }

    /// Zeichen, die in einer Adresse in Klammern nicht stehen dürfen.
    private static func address(_ address: String) -> String {
        var result = address.filter { !$0.isNewline }
        for (character, code) in [(" ", "%20"), ("(", "%28"), (")", "%29"), ("<", "%3C"), (">", "%3E"), ("\\", "%5C"), ("|", "%7C")] {
            result = result.replacingOccurrences(of: character, with: code)
        }
        return result
    }

    // MARK: Schreiben

    private static func marks(_ piece: InlinePiece) -> Set<Mark> {
        let style: InlineStyle
        switch piece {
        case .text(_, let own), .image(_, _, _, let own): style = own
        case .lineBreak: return []
        }
        var result = Set<Mark>()
        if let link = style.link { result.insert(.link(link)) }
        if style.isBold { result.insert(.bold) }
        if style.isItalic { result.insert(.italic) }
        if style.isStruck { result.insert(.strike) }
        if style.script != 0 { result.insert(style.script > 0 ? .superscript : .subscript) }
        return result
    }

    private static func write(_ pieces: [InlinePiece], _ mode: Mode) -> String {
        let marks = pieces.map(marks)
        func open(_ mark: Mark) -> String {
            let usesTags = mode == .tags || mode == .everythingEscaped
            return switch mark {
            case .link: "["
            case .bold: usesTags ? "<b>" : "**"
            case .italic: usesTags ? "<i>" : mode == .underscores ? "_" : "*"
            case .strike: usesTags ? "<s>" : "~~"
            case .superscript: "<sup>"
            case .subscript: "<sub>"
            }
        }
        func close(_ mark: Mark) -> String {
            if case .link(let target) = mark {
                return "](" + target.replacing(#/&(?=#?\w+;)/#, with: "&amp;") + ")"
            }
            let start = open(mark)
            return start.hasPrefix("<") ? "</" + start.dropFirst() : start
        }
        /// So viele Stücke lang gilt das Format ab hier noch.
        func reach(_ mark: Mark, from index: Int) -> Int { marks[index...].prefix { $0.contains(mark) }.count }
        func order(_ mark: Mark) -> Int {
            switch mark {
            case .link: 0
            case .bold: 1
            case .italic: 2
            case .strike: 3
            case .superscript, .subscript: 4
            }
        }

        var result = "", stack: [Mark] = []
        for (index, piece) in pieces.enumerated() {
            let wanted = marks[index]
            if let first = stack.firstIndex(where: { !wanted.contains($0) }) {
                for mark in stack[first...].reversed() { result += close(mark) }
                stack.removeSubrange(first...)
            }
            // Eine Adresse, die sich selbst zeigt, braucht keinen eigenen Text.
            if case .text(let text, let style) = piece, let link = style.link, !style.isCode, !stack.contains(.link(link)),
               reach(.link(link), from: index) == 1, wanted.count == 1,
               link == text && (text.hasPrefix("https://") || text.hasPrefix("http://")) || link == "mailto:" + text {
                result += "<\(text)>"
                continue
            }
            // Was am längsten gilt, steht außen.
            for mark in wanted.subtracting(stack).sorted(by: {
                let (left, right) = (reach($0, from: index), reach($1, from: index))
                return left != right ? left > right : order($0) < order($1)
            }) {
                result += open(mark)
                stack.append(mark)
            }
            switch piece {
            case .lineBreak: result += "\\\n"
            case .image(let source, let alternative, _, _):
                result += "![\(escaped(alternative, before: nil, mode))](\(source.replacing(#/&(?=#?\w+;)/#, with: "&amp;")))"
            case .text(let text, let style):
                if style.isCode {
                    let fence = String(repeating: "`", count: longestRun(of: "`", in: text) + 1)
                    // Je ein Leerzeichen am Anfang und Ende fällt beim Lesen weg.
                    let isSpaced = text.hasPrefix(" ") && text.hasSuffix(" ") && !text.allSatisfy { $0 == " " }
                    let isPadded = isSpaced || text.hasPrefix("`") || text.hasSuffix("`")
                    result += fence + (isPadded ? " \(text) " : text) + fence
                } else {
                    result += escaped(text, before: result.last, mode)
                }
            }
        }
        for mark in stack.reversed() { result += close(mark) }
        return result.components(separatedBy: "\n").map(escapedStart).joined(separator: "\n")
    }

    private static func escaped(_ text: String, before: Character?, _ mode: Mode) -> String {
        let characters = Array(text)
        var result = ""
        for (index, character) in characters.enumerated() {
            let isSpecial: Bool
            switch character {
            case _ where mode == .everythingEscaped: isSpecial = character.isASCII && (character.isPunctuation || character.isSymbol)
            case "\\", "`", "*", "[", "]", "<", "~": isSpecial = true
            case "_":
                // Innerhalb von Wörtern und Adressen hat „_“ keine Bedeutung.
                let left = index > 0 ? characters[index - 1] : before, right = index + 1 < characters.count ? characters[index + 1] : nil
                let isWord = { (character: Character?) in character.map { $0.isLetter || $0.isNumber } ?? false }
                isSpecial = !(isWord(left) && isWord(right))
            case "&": isSpecial = String(characters[index...].prefix(40)).firstMatch(of: #/^&#?\w+;/#) != nil
            default: isSpecial = false
            }
            if isSpecial { result.append("\\") }
            result.append(character)
        }
        return result
    }

    /// Am Zeilenanfang bedeuten manche Zeichen eine Überschrift, eine Liste, ein Zitat oder eine Linie.
    private static func escapedStart(_ line: String) -> String {
        if let match = line.firstMatch(of: #/^\d{1,9}(?=[.)](?:\s|$))/#) {
            return match.output + "\\" + line[match.range.upperBound...]
        }
        return line.firstMatch(of: #/^(?:[-+](?=[-\s]|$)|#{1,6}(?:\s|$)|>|=+\s*$)/#) != nil ? "\\" + line : line
    }
}
