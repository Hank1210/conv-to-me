import Foundation

struct InlineStyle: Hashable {
    var isBold = false, isItalic = false, isStruck = false, isCode = false, isUnderlined = false
    /// > 0 hoch-, < 0 tiefgestellt.
    var script = 0
    var link: String?
}

enum InlinePiece: Hashable {
    case text(String, InlineStyle)
    case lineBreak
    case image(source: String, alternative: String, width: Double?, InlineStyle)
}

/// Gliederung eines Texts, wie HTML und Markdown sie beide kennen.
enum MarkupBlock {
    struct Item {
        var blocks: [MarkupBlock]
    }

    struct Cell {
        var blocks: [MarkupBlock] = []
        var columnSpan = 1, rowSpan = 1
        var isHeader = false
        /// `left`, `center` oder `right`.
        var alignment: String?
    }

    case heading(Int, [InlinePiece])
    case paragraph([InlinePiece])
    case code(String, language: String?)
    case quote([MarkupBlock])
    /// `start` ist `nil` bei Aufzählungen.
    case list(start: Int?, [Item])
    case table([[Cell]])
    case rule

    static func blocks(of nodes: [HTMLNode]) -> [MarkupBlock] {
        var reader = MarkupReader()
        for node in nodes { reader.read(node, InlineStyle()) }
        return reader.finish()
    }
}

/// Übersetzt den HTML-Baum in Blöcke. Fließtext zwischen Blöcken wird zum Absatz.
private struct MarkupReader {
    private var blocks: [MarkupBlock] = []
    private var pieces: [InlinePiece] = []

    private static let skipped: Set = ["title", "script", "style", "template", "svg", "iframe", "object", "audio",
                                       "video", "canvas", "select", "textarea", "button", "noscript", "map"]
    private static let containers: Set = ["html", "head", "body", "p", "div", "section", "article", "main", "header", "footer", "nav",
                                          "aside", "figure", "figcaption", "address", "form", "fieldset", "legend", "details",
                                          "summary", "center", "hgroup", "dl", "dd", "li", "caption", "tr", "td", "th", "search"]

    mutating func finish() -> [MarkupBlock] {
        flush()
        return blocks
    }

    private static func blocks(of nodes: [HTMLNode], _ style: InlineStyle) -> [MarkupBlock] {
        var reader = MarkupReader()
        for node in nodes { reader.read(node, style) }
        return reader.finish()
    }

    private mutating func flush() {
        var paragraph: [InlinePiece] = []
        func close(_ blocks: inout [MarkupBlock]) {
            let content = Inline.collapsed(paragraph)
            if !Inline.isBlank(content) { blocks.append(.paragraph(content)) }
            paragraph = []
        }
        // Zwei Umbrüche hintereinander sollen einen neuen Absatz zeigen.
        var breaks = 0
        for piece in pieces {
            switch piece {
            case .lineBreak: breaks += 1
            case .text(let text, _) where breaks > 0 && Inline.isSpace(text): continue
            default:
                if breaks == 1 { paragraph.append(.lineBreak) } else if breaks > 1 { close(&blocks) }
                breaks = 0
                paragraph.append(piece)
            }
        }
        close(&blocks)
        pieces = []
    }

    mutating func read(_ node: HTMLNode, _ outer: InlineStyle) {
        guard case .element(let element) = node else {
            if case .text(let text) = node { pieces.append(.text(text, outer)) }
            return
        }
        let css = (element.attributes["style"] ?? "").lowercased().filter { !$0.isWhitespace }
        guard !Self.skipped.contains(element.name), element.attributes["hidden"] == nil, !css.contains("display:none") else { return }

        var style = outer
        // Exporte aus Textverarbeitungen geben Fett und Kursiv oft nur als Format an.
        if let range = css.range(of: "font-weight:") {
            let weight = css[range.upperBound...].prefix { $0 != ";" }
            style.isBold = weight.hasPrefix("bold") || (Int(weight) ?? 0) >= 600
        }
        if css.contains("font-style:italic") { style.isItalic = true }

        func children(_ reader: inout MarkupReader) { for child in element.children { reader.read(child, style) } }
        switch element.name {
        case "br": pieces.append(.lineBreak)
        case "wbr": break
        case "img":
            let source = (element.attributes["src"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let alternative = Inline.singleLine(element.attributes["alt"] ?? "")
            if !source.isEmpty || !alternative.isEmpty {
                pieces.append(.image(source: source, alternative: alternative,
                                     width: element.attributes["width"].flatMap(Double.init), style))
            }
        case "input":
            if element.attributes["type"]?.lowercased() == "checkbox" {
                pieces.append(.text(element.attributes["checked"] == nil ? "☐ " : "☑ ", outer))
            }
        case "h1", "h2", "h3", "h4", "h5", "h6":
            flush()
            let content = Inline.collapsed(Inline.pieces(of: Self.blocks(of: element.children, style)))
            if !Inline.isBlank(content) { blocks.append(.heading(Int(element.name.suffix(1))!, content)) }
        case "hr":
            flush()
            blocks.append(.rule)
        case "pre":
            flush()
            var text = element.text.replacingOccurrences(of: "\r\n", with: "\n")
            if text.hasPrefix("\n") { text.removeFirst() }
            while text.hasSuffix("\n") { text.removeLast() }
            if !text.isEmpty { blocks.append(.code(text, language: Self.language(element))) }
        case "blockquote":
            flush()
            let content = Self.blocks(of: element.children, style)
            if !content.isEmpty { blocks.append(.quote(content)) }
        case "ul", "ol", "menu", "dir":
            flush()
            readList(element, style)
        case "table":
            flush()
            readTable(element, style)
        case "dt":
            flush()
            style.isBold = true
            children(&self)
            flush()
        case let name where Self.containers.contains(name):
            flush()
            children(&self)
            flush()
        case "a":
            let target = (element.attributes["href"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let isScript = target.filter { !$0.isWhitespace }.lowercased().hasPrefix("javascript:")
            if !target.isEmpty, !isScript { style.link = target }
            children(&self)
        case "q":
            pieces.append(.text("\"", style))
            children(&self)
            pieces.append(.text("\"", style))
        default:
            switch element.name {
            case "b", "strong": if !css.contains("font-weight:") { style.isBold = true }
            case "i", "em", "cite", "dfn", "var": style.isItalic = true
            case "s", "strike", "del": style.isStruck = true
            case "u", "ins": style.isUnderlined = true
            case "code", "kbd", "samp", "tt": style.isCode = true
            case "sup": style.script = 1
            case "sub": style.script = -1
            default: break
            }
            children(&self)
        }
    }

    /// Aus Klassen wie `language-swift` oder `highlight-source-swift`, am Block oder an seinem `<code>`.
    private static func language(_ element: HTMLElement) -> String? {
        let inner = element.children.compactMap { if case .element(let child) = $0 { child.attributes["class"] } else { nil } }
        for name in ([element.attributes["class"] ?? ""] + inner).joined(separator: " ").split(separator: " ") {
            for prefix in ["language-", "lang-", "highlight-source-"] where name.hasPrefix(prefix) && name.count > prefix.count {
                return String(name.dropFirst(prefix.count))
            }
        }
        return nil
    }

    private mutating func readList(_ element: HTMLElement, _ style: InlineStyle) {
        var items: [MarkupBlock.Item] = []
        for case .element(let child) in element.children {
            let content = Self.blocks(of: child.name == "li" ? child.children : [.element(child)], style)
            if child.name == "li" || items.isEmpty {
                items.append(MarkupBlock.Item(blocks: content))
            } else {
                // Eine Liste direkt in der Liste gehört zum Punkt davor.
                items[items.count - 1].blocks += content
            }
        }
        guard !items.isEmpty else { return }
        let start = element.name == "ol" ? min(max(Int(element.attributes["start"] ?? "") ?? 1, 0), 99_999_999) : nil
        blocks.append(.list(start: start, items))
    }

    private mutating func readTable(_ element: HTMLElement, _ style: InlineStyle) {
        var rows: [[MarkupBlock.Cell]] = []
        func collect(_ children: [HTMLNode]) {
            for case .element(let child) in children {
                switch child.name {
                case "caption": blocks += Self.blocks(of: child.children, style)
                case "tr":
                    rows.append(child.children.compactMap { node in
                        guard case .element(let cell) = node, ["td", "th"].contains(cell.name) else { return nil }
                        let css = (cell.attributes["style"] ?? "").lowercased().filter { !$0.isWhitespace }
                        let alignment = ["left", "center", "right"].first {
                            css.contains("text-align:\($0)") || cell.attributes["align"]?.lowercased() == $0
                        }
                        let span = { (name: String) in min(max(Int(cell.attributes[name] ?? "") ?? 1, 1), 100) }
                        return MarkupBlock.Cell(blocks: Self.blocks(of: cell.children, style), columnSpan: span("colspan"),
                                                rowSpan: span("rowspan"), isHeader: cell.name == "th", alignment: alignment)
                    })
                default: collect(child.children)
                }
            }
        }
        collect(element.children)
        rows.removeAll(where: \.isEmpty)
        if !rows.isEmpty { blocks.append(.table(rows)) }
    }
}

enum Inline {
    private static let spaces: Set<Character> = [" ", "\t", "\n", "\r", "\r\n", "\u{0C}"]

    static func isSpace(_ text: String) -> Bool { text.allSatisfy(spaces.contains) }

    static func singleLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func isBlank(_ pieces: [InlinePiece]) -> Bool {
        pieces.allSatisfy { piece in
            switch piece {
            case .text(let text, _): text.allSatisfy(\.isWhitespace)
            case .lineBreak: true
            case .image: false
            }
        }
    }

    /// Leerraum wie im Browser: mehrere Zeichen werden eines, an Rändern und Umbrüchen keines.
    static func collapsed(_ pieces: [InlinePiece]) -> [InlinePiece] {
        var result: [InlinePiece] = [], endsWithSpace = true
        func trimEnd() {
            while case .text(let text, let style)? = result.last, text.last == " " {
                result.removeLast()
                if text.count > 1 { result.append(.text(String(text.dropLast()), style)) }
            }
        }
        for piece in pieces {
            switch piece {
            case .text(let text, let style):
                var collapsed = ""
                for part in text.split(separator: "\u{2028}", omittingEmptySubsequences: false).enumerated() {
                    if part.offset > 0 {
                        if !collapsed.isEmpty { result.append(.text(collapsed, style)) }
                        trimEnd()
                        result.append(.lineBreak)
                        (collapsed, endsWithSpace) = ("", true)
                    }
                    for character in part.element {
                        let isSpace = spaces.contains(character)
                        if !isSpace { collapsed.append(character) } else if !endsWithSpace { collapsed.append(" ") }
                        endsWithSpace = isSpace
                    }
                }
                guard !collapsed.isEmpty else { continue }
                if case .text(let before, style)? = result.last {
                    result[result.count - 1] = .text(before + collapsed, style)
                } else {
                    result.append(.text(collapsed, style))
                }
            case .lineBreak:
                trimEnd()
                result.append(.lineBreak)
                endsWithSpace = true
            case .image:
                result.append(piece)
                endsWithSpace = false
            }
        }
        trimEnd()
        while result.last == .lineBreak { result.removeLast(); trimEnd() }
        return Array(result.drop { $0 == .lineBreak })
    }

    /// Der Inhalt mehrerer Blöcke als Fließtext, für Überschriften und Tabellenzellen.
    static func pieces(of blocks: [MarkupBlock]) -> [InlinePiece] {
        var result: [InlinePiece] = []
        func add(_ pieces: [InlinePiece]) {
            if !result.isEmpty { result.append(.lineBreak) }
            result += pieces
        }
        for block in blocks {
            switch block {
            case .heading(_, let pieces), .paragraph(let pieces): add(pieces)
            case .code(let text, _):
                for line in text.components(separatedBy: "\n") { add([.text(line, InlineStyle(isCode: true))]) }
            case .quote(let blocks): add(pieces(of: blocks))
            case .list(let start, let items):
                for (index, item) in items.enumerated() {
                    add([.text(start.map { "\($0 + index). " } ?? "• ", InlineStyle())] + pieces(of: item.blocks))
                }
            case .table(let rows): for row in rows { for cell in row { add(pieces(of: cell.blocks)) } }
            case .rule: break
            }
        }
        return result
    }
}
