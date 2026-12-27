import Foundation
import Markdown

/// Markdown (GitHub Flavored) → HTML.
struct MarkdownRenderer: MarkupVisitor {
    private var linksAddresses: Bool
    private var slugs: [String: Int] = [:]
    private var isInLink = false

    /// Der Inhalt für `<body>`. `linksAddresses` macht wie GitHub aus nackten Adressen Links.
    static func html(_ markdown: String, linksAddresses: Bool = true) -> String {
        var renderer = MarkdownRenderer(linksAddresses: linksAddresses)
        let (frontMatter, text) = splitFrontMatter(LineEndings.converted(markdown, to: .lf))
        let start = frontMatter.map { "<pre><code class=\"language-yaml\">\(OfficeXML.escaped($0))\n</code></pre>\n" } ?? ""
        return start + renderer.visit(Document(parsing: text, options: [.disableSmartOpts, .disableSourcePosOpts]))
    }

    static func page(_ markdown: String, title: String, hasStyle: Bool) -> String {
        let style = hasStyle ? "<style>\n\(stylesheet)\n</style>\n" : ""
        // Skripte aus der Markdown-Datei dürfen beim Öffnen der Seite nicht laufen.
        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="script-src 'none'; object-src 'none'">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(OfficeXML.escaped(title))</title>
        \(style)</head>
        <body>
        \(html(markdown))</body>
        </html>

        """
    }

    private static let stylesheet = """
    :root { color-scheme: light dark; }
    body { font: 16px/1.6 -apple-system, "Segoe UI", Roboto, Helvetica, Arial, sans-serif; max-width: 46em; margin: 2em auto; padding: 0 1em; }
    h1, h2, h3, h4, h5, h6 { line-height: 1.25; margin: 1.5em 0 0.6em; }
    h1, h2 { padding-bottom: 0.3em; border-bottom: 1px solid #8884; }
    pre, code { font-family: ui-monospace, Menlo, Consolas, monospace; font-size: 0.9em; }
    code { background: #8882; border-radius: 4px; padding: 0.15em 0.35em; }
    pre { background: #8882; border-radius: 6px; padding: 1em; overflow-x: auto; }
    pre code { background: none; padding: 0; font-size: 1em; }
    blockquote { margin: 1em 0; padding: 0 1em; border-left: 4px solid #8886; }
    table { border-collapse: collapse; }
    th, td { border: 1px solid #8886; padding: 0.4em 0.8em; vertical-align: top; }
    th { background: #8882; }
    li.task { list-style: none; }
    li.task > input { margin: 0 0.4em 0 -1.4em; }
    img { max-width: 100%; }
    hr { border: 0; border-top: 1px solid #8886; margin: 2em 0; }
    @media print { pre { white-space: pre-wrap; } }
    """

    /// Angaben am Dateianfang zwischen zwei Zeilen `---`. Markdown sähe darin eine Linie und eine Überschrift.
    private static func splitFrontMatter(_ text: String) -> (String?, String) {
        guard text.hasPrefix("---\n"), let match = text.firstMatch(of: #/\A---\n((?:[^\n]*\n)*?)(?:---|\.\.\.)[ \t]*(?:\n|\z)/#),
              match.output.1.firstMatch(of: #/\A[A-Za-z_][\w \-]*:/#) != nil else { return (nil, text) }
        return (match.output.1.trimmingCharacters(in: .newlines), String(text[match.range.upperBound...]))
    }

    // MARK: Blöcke

    mutating func defaultVisit(_ markup: Markup) -> String { children(markup) }

    private mutating func children(_ markup: Markup) -> String {
        var result = "", text = ""
        for child in markup.children {
            // Der Leser zerlegt Text an Sonderzeichen; eine Adresse ist erst im Ganzen zu erkennen.
            if let part = child as? Markdown.Text { text += part.string; continue }
            result += plain(text) + visit(child)
            text = ""
        }
        return result + plain(text)
    }

    mutating func visitHeading(_ heading: Heading) -> String {
        let content = children(heading)
        // Dieselben Namen wie bei GitHub, damit Verweise aus einem Inhaltsverzeichnis treffen.
        let name = String(heading.plainText.lowercased().unicodeScalars.compactMap { scalar -> Character? in
            if scalar == " " { return "-" }
            return CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" ? Character(scalar) : nil
        })
        let count = slugs[name, default: 0]
        slugs[name] = count + 1
        let id = name.isEmpty ? "" : " id=\"\(OfficeXML.escaped(count == 0 ? name : "\(name)-\(count)"))\""
        return "<h\(heading.level)\(id)>\(content)</h\(heading.level)>\n"
    }

    mutating func visitParagraph(_ paragraph: Paragraph) -> String { "<p>\(children(paragraph))</p>\n" }
    mutating func visitBlockQuote(_ quote: BlockQuote) -> String { "<blockquote>\n\(children(quote))</blockquote>\n" }
    mutating func visitThematicBreak(_ rule: ThematicBreak) -> String { "<hr>\n" }
    mutating func visitHTMLBlock(_ html: HTMLBlock) -> String { Self.filtered(html.rawHTML) }

    mutating func visitCodeBlock(_ block: CodeBlock) -> String {
        let language = block.language?.split(separator: " ").first.map { " class=\"language-\(OfficeXML.escaped(String($0)))\"" } ?? ""
        return "<pre><code\(language)>\(OfficeXML.escaped(block.code))</code></pre>\n"
    }

    mutating func visitUnorderedList(_ list: UnorderedList) -> String { "<ul>\n\(children(list))</ul>\n" }

    mutating func visitOrderedList(_ list: OrderedList) -> String {
        "<ol\(list.startIndex == 1 ? "" : " start=\"\(list.startIndex)\"")>\n\(children(list))</ol>\n"
    }

    mutating func visitListItem(_ item: ListItem) -> String {
        var content = ""
        for (index, child) in item.children.enumerated() {
            // Der erste Absatz steht ohne eigenes Element, sonst rücken einfache Listen weit auseinander.
            if index == 0, let paragraph = child as? Paragraph {
                content += children(paragraph) + (item.childCount > 1 ? "\n" : "")
            } else {
                content += visit(child)
            }
        }
        guard let checkbox = item.checkbox else { return "<li>\(content)</li>\n" }
        return "<li class=\"task\"><input type=\"checkbox\" disabled\(checkbox == .checked ? " checked" : "")> \(content)</li>\n"
    }

    mutating func visitTable(_ table: Markdown.Table) -> String {
        func row(_ cells: some Sequence<Markup>, _ tag: String) -> String {
            let content = cells.enumerated().map { column, cell in
                let alignment = column < table.columnAlignments.count ? table.columnAlignments[column] : nil
                let style = switch alignment {
                case .left: " style=\"text-align: left\""
                case .center: " style=\"text-align: center\""
                case .right: " style=\"text-align: right\""
                case nil: ""
                }
                // Der Leser verbindet „^“-Zellen mit der Zeile darüber. GitHub tut das nicht.
                let text = (cell as? Markdown.Table.Cell)?.rowspan == 0 ? "^" : children(cell)
                return "<\(tag)\(style)>\(text)</\(tag)>"
            }.joined()
            return "<tr>\(content)</tr>\n"
        }
        let rows = table.body.children.map { row($0.children, "td") }.joined()
        return "<table>\n<thead>\n\(row(table.head.children, "th"))</thead>\n"
            + (rows.isEmpty ? "" : "<tbody>\n\(rows)</tbody>\n") + "</table>\n"
    }

    // MARK: Text

    mutating func visitText(_ text: Markdown.Text) -> String { plain(text.string) }
    mutating func visitEmphasis(_ text: Emphasis) -> String { "<em>\(children(text))</em>" }
    mutating func visitStrong(_ text: Strong) -> String { "<strong>\(children(text))</strong>" }
    mutating func visitStrikethrough(_ text: Strikethrough) -> String { "<del>\(children(text))</del>" }
    mutating func visitInlineCode(_ code: InlineCode) -> String { "<code>\(OfficeXML.escaped(code.code))</code>" }
    mutating func visitInlineHTML(_ html: InlineHTML) -> String { Self.filtered(html.rawHTML) }
    mutating func visitLineBreak(_ lineBreak: LineBreak) -> String { "<br>\n" }
    mutating func visitSoftBreak(_ softBreak: SoftBreak) -> String { "\n" }

    mutating func visitLink(_ link: Link) -> String {
        let wasInLink = isInLink
        isInLink = true
        defer { isInLink = wasInLink }
        let content = children(link), target = link.destination ?? ""
        guard !target.filter({ !$0.isWhitespace }).lowercased().hasPrefix("javascript:") else { return content }
        return "<a href=\"\(OfficeXML.escaped(target))\"\(Self.title(link.title))>\(content)</a>"
    }

    mutating func visitImage(_ image: Image) -> String {
        "<img src=\"\(OfficeXML.escaped(image.source ?? ""))\" alt=\"\(OfficeXML.escaped(image.plainText))\"\(Self.title(image.title))>"
    }

    private static func title(_ title: String?) -> String {
        title.map { $0.isEmpty ? "" : " title=\"\(OfficeXML.escaped($0))\"" } ?? ""
    }

    /// Elemente, die auch GitHub nicht durchlässt, etwa Skripte; sie erscheinen als Text.
    private static func filtered(_ html: String) -> String {
        html.replacing(#/<(?=/?(?:title|textarea|style|xmp|iframe|noembed|noframes|script|plaintext)\b)/#.ignoresCase(), with: "&lt;")
    }

    private func plain(_ text: String) -> String {
        guard linksAddresses, !isInLink, text.contains("://") || text.contains("www.") else { return OfficeXML.escaped(text) }
        var result = "", position = text.startIndex
        for match in text.matches(of: #/(?:https?://|www\.)[^\s<]+/#.ignoresCase()) {
            if match.range.lowerBound > text.startIndex {
                let before = text[text.index(before: match.range.lowerBound)]
                guard !before.isLetter, !before.isNumber else { continue }
            }
            var address = match.output
            while let last = address.last {
                // Satzzeichen am Ende gehören zum Satz, eine Klammer nur, wenn sie nicht in der Adresse beginnt.
                let isLoose = last == ")" && address.filter { $0 == ")" }.count > address.filter { $0 == "(" }.count
                guard "?!.,:;*_~'\"“”".contains(last) || isLoose else { break }
                address = address.dropLast()
            }
            guard address.contains("."), !address.hasSuffix("://") else { continue }
            let target = address.lowercased().hasPrefix("www.") ? "http://\(address)" : String(address)
            result += OfficeXML.escaped(String(text[position..<address.startIndex]))
                + "<a href=\"\(OfficeXML.escaped(target))\">\(OfficeXML.escaped(String(address)))</a>"
            position = address.endIndex
        }
        return result + OfficeXML.escaped(String(text[position...]))
    }
}
