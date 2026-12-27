import AppKit

/// Setzt Blöcke als Text mit Formaten, die Grundlage für PDF, DOCX, RTF und reinen Text.
struct DocumentBuilder {
    private static let bodySize: CGFloat = 11
    private static let codeSize: CGFloat = 9.5
    private static let headingSizes: [CGFloat] = [20, 16, 13.5, 12, 11, 11]

    private struct Context {
        var lists: [NSTextList] = []
        /// Steht vor dem nächsten Absatz.
        var marker: String?
        /// Einzug durch Zitate und die Listen um sie herum.
        var indent: CGFloat = 0
        var quoteBars: [CGFloat] = []
        var blocks: [NSTextBlock] = []
        var isInTable = false
        var alignment = NSTextAlignment.natural
        var isBold = false
    }

    private let result = NSMutableAttributedString()

    static func content(_ blocks: [MarkupBlock]) throws -> DocumentContent {
        let builder = DocumentBuilder()
        var context = Context()
        try builder.add(blocks, &context)
        return DocumentContent(text: builder.result)
    }

    private func add(_ blocks: [MarkupBlock], _ context: inout Context) throws {
        for block in blocks {
            try Task.checkCancellation()
            switch block {
            case .heading(let level, let pieces):
                let size = Self.headingSizes[level - 1]
                let text = inline(pieces, size: size, isBold: true)
                addParagraph(text, &context, before: context.isInTable ? 0 : size * 0.9, after: size * 0.4,
                             heading: context.lists.isEmpty && !context.isInTable ? level : 0)
            case .paragraph(let pieces): addParagraph(inline(pieces, size: Self.bodySize, isBold: context.isBold), &context)
            case .code(let code, _): addCode(code, &context)
            case .quote(let blocks):
                addMarkerAlone(&context)
                var inner = context
                let left = context.indent + CGFloat(context.lists.count) * 24
                inner.quoteBars.append(left)
                inner.indent = left + 14
                inner.lists = []
                try add(blocks, &inner)
                if !context.isInTable { endSpacing(12) }
            case .list(let start, let items):
                addMarkerAlone(&context)
                let formats: [NSTextList.MarkerFormat] = [.disc, .circle, .square]
                let list = NSTextList(markerFormat: start == nil ? formats[context.lists.count % 3] : .decimal, options: 0)
                if let start { list.startingItemNumber = start }
                for (index, item) in items.enumerated() {
                    var inner = context
                    inner.lists.append(list)
                    inner.marker = start.map { "\($0 + index)." } ?? ["•", "◦", "▪"][context.lists.count % 3]
                    try add(item.blocks, &inner)
                    addMarkerAlone(&inner)
                }
                if context.lists.isEmpty, !context.isInTable { endSpacing(9) }
            case .table(let rows):
                addMarkerAlone(&context)
                try addTable(rows, context)
            case .rule:
                addMarkerAlone(&context)
                addRule(context)
            }
        }
    }

    /// Mindestabstand nach dem zuletzt gesetzten Absatz.
    private func endSpacing(_ space: CGFloat) {
        guard result.length > 0 else { return }
        let range = (result.string as NSString).paragraphRange(for: NSRange(location: result.length - 1, length: 0))
        guard let old = result.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle,
              let style = old.mutableCopy() as? NSMutableParagraphStyle else { return }
        style.paragraphSpacing = max(style.paragraphSpacing, space)
        result.addAttribute(.paragraphStyle, value: style, range: range)
    }

    /// Ein Listenpunkt, der nicht mit Text beginnt, bekommt trotzdem sein Zeichen.
    private func addMarkerAlone(_ context: inout Context) {
        if context.marker != nil { addParagraph(NSMutableAttributedString(), &context) }
    }

    private func style(_ context: Context) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.alignment = context.alignment
        style.textBlocks = context.blocks
        style.lineHeightMultiple = 1.15
        if !context.lists.isEmpty {
            let depth = CGFloat(context.lists.count)
            style.textLists = context.lists
            ListMarkers.setIndent(style, marker: context.indent + depth * 24 - 12, text: context.indent + depth * 24)
        } else {
            (style.firstLineHeadIndent, style.headIndent) = (context.indent, context.indent)
        }
        return style
    }

    private func addParagraph(_ text: NSMutableAttributedString, _ context: inout Context, before: CGFloat = 0,
                              after: CGFloat = 7, heading: Int = 0) {
        let style = style(context)
        style.headerLevel = heading
        style.paragraphSpacingBefore = result.length == 0 ? 0 : before
        style.paragraphSpacing = context.isInTable ? 0 : context.lists.isEmpty ? after : 3
        if let marker = context.marker {
            text.insert(NSAttributedString(string: "\t\(marker)\t", attributes: [.font: Self.font(Self.bodySize)]), at: 0)
            context.marker = nil
        } else if !context.lists.isEmpty {
            style.firstLineHeadIndent = style.headIndent
        }
        append(text, style, context)
    }

    private func append(_ text: NSMutableAttributedString, _ style: NSParagraphStyle, _ context: Context) {
        let end = text.length > 0 ? text.attribute(.font, at: text.length - 1, effectiveRange: nil) : nil
        text.append(NSAttributedString(string: "\n", attributes: [.font: end ?? Self.font(Self.bodySize)]))
        let all = NSRange(location: 0, length: text.length)
        text.addAttribute(.paragraphStyle, value: style, range: all)
        if !context.quoteBars.isEmpty {
            text.addAttributes([.quoteLevel: context.quoteBars.count, .quoteBars: context.quoteBars], range: all)
        }
        result.append(text)
    }

    private func addCode(_ code: String, _ context: inout Context) {
        addMarkerAlone(&context)
        let left = context.indent + CGFloat(context.lists.count) * 24
        let style = style(context)
        style.alignment = .left
        style.lineHeightMultiple = 0
        (style.firstLineHeadIndent, style.headIndent, style.tabStops) = (left + 8, left + 8, [])
        (style.tailIndent, style.paragraphSpacingBefore, style.paragraphSpacing) = (-8, result.length == 0 ? 0 : 8, 14)
        style.defaultTabInterval = 24
        // Ein einziger Absatz: So bleiben auch Leerzeilen in jedem Format Teil des Blocks.
        let text = NSMutableAttributedString(string: code.replacingOccurrences(of: "\n", with: "\u{2028}"),
                                             attributes: [.font: Self.codeFont(Self.codeSize)])
        append(text, style, context)
        result.addAttribute(.codeBlock, value: left, range: NSRange(location: result.length - text.length, length: text.length))
    }

    private func addRule(_ context: Context) {
        let style = style(context)
        style.textLists = []
        (style.paragraphSpacingBefore, style.paragraphSpacing) = (6, 10)
        let text = NSMutableAttributedString()
        append(text, style, context)
        let end = NSRange(location: result.length - 1, length: 1)
        result.addAttributes([.isRule: true, .font: Self.font(6)], range: end)
    }

    private func addTable(_ rows: [[MarkupBlock.Cell]], _ context: Context) throws {
        var taken = Array(repeating: Set<Int>(), count: rows.count), places: [(cell: MarkupBlock.Cell, row: Int, column: Int)] = []
        for (row, cells) in rows.enumerated() {
            var column = 0
            for cell in cells {
                while taken[row].contains(column) { column += 1 }
                for down in row..<min(row + cell.rowSpan, rows.count) { taken[down].formUnion(column..<(column + cell.columnSpan)) }
                places.append((cell, row, column))
                column += cell.columnSpan
            }
        }
        let table = NSTextTable()
        table.numberOfColumns = (taken.compactMap { $0.max() }.max() ?? 0) + 1
        table.collapsesBorders = true
        // Kurze Zeilen auffüllen, sonst fehlt dort der Rahmen.
        for row in rows.indices {
            for column in 0..<table.numberOfColumns where !taken[row].contains(column) { places.append((MarkupBlock.Cell(), row, column)) }
        }
        places.sort { ($0.row, $0.column) < ($1.row, $1.column) }
        for (cell, row, column) in places {
            let block = NSTextTableBlock(table: table, startingRow: row, rowSpan: min(cell.rowSpan, rows.count - row),
                                         startingColumn: column, columnSpan: cell.columnSpan)
            block.setWidth(4, type: .absoluteValueType, for: .padding)
            block.setWidth(0.5, type: .absoluteValueType, for: .border)
            block.setBorderColor(NSColor(srgbRed: 0.6, green: 0.6, blue: 0.6, alpha: 1))
            if cell.isHeader { block.backgroundColor = NSColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1) }
            var inner = Context(blocks: context.blocks + [block], isInTable: true)
            inner.isBold = cell.isHeader
            inner.alignment = ["center": .center, "right": .right][cell.alignment ?? ""] ?? .natural
            let start = result.length
            try add(cell.blocks, &inner)
            if result.length == start { addParagraph(NSMutableAttributedString(), &inner) }
        }
        // Abstand nach der Tabelle; Zellen selbst haben keinen.
        var after = Context(blocks: context.blocks)
        let start = result.length
        addParagraph(NSMutableAttributedString(), &after, after: 0)
        result.addAttribute(.font, value: Self.font(6), range: NSRange(location: start, length: result.length - start))
    }

    // MARK: Text

    private static func font(_ size: CGFloat, bold: Bool = false, italic: Bool = false) -> NSFont {
        DocumentFont.font("Helvetica", size: size, bold: bold, italic: italic)
    }

    private static func codeFont(_ size: CGFloat, bold: Bool = false, italic: Bool = false) -> NSFont {
        DocumentFont.font("Menlo", size: size, bold: bold, italic: italic)
    }

    private func inline(_ pieces: [InlinePiece], size: CGFloat, isBold: Bool) -> NSMutableAttributedString {
        let text = NSMutableAttributedString()
        for piece in pieces {
            switch piece {
            case .lineBreak: text.append(NSAttributedString(string: "\u{2028}", attributes: [.font: Self.font(size)]))
            case .text(let string, let style):
                text.append(NSAttributedString(string: string, attributes: attributes(style, size: size, isBold: isBold)))
            case .image(let source, let alternative, let width, let style):
                if let data = Self.embedded(source), let attachment = EmbeddedImage.attachment(data, size: nil) {
                    // HTML gibt Maße in Pixel an, 96 davon sind ein Zoll.
                    let natural = attachment.bounds.size, scale = width.map { $0 * 0.75 / natural.width } ?? 1
                    let size = CGSize(width: natural.width * scale, height: natural.height * scale)
                    text.append(NSAttributedString(attachment: EmbeddedImage.attachment(data, size: size) ?? attachment))
                } else if !alternative.isEmpty {
                    // Bilder im Netz oder in Nachbardateien darf die App nicht laden.
                    text.append(NSAttributedString(string: alternative, attributes: attributes(style, size: size, isBold: isBold)))
                }
            }
        }
        return text
    }

    private func attributes(_ style: InlineStyle, size: CGFloat, isBold: Bool) -> [NSAttributedString.Key: Any] {
        let bold = style.isBold || isBold
        var result: [NSAttributedString.Key: Any] = [
            .font: style.isCode ? Self.codeFont(size * 0.88, bold: bold, italic: style.isItalic)
                : Self.font(size, bold: bold, italic: style.isItalic)]
        if style.isStruck { result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if style.isUnderlined || style.link != nil { result[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if let link = style.link {
            result[.link] = link
            result[.foregroundColor] = NSColor(srgbRed: 0.02, green: 0.39, blue: 0.76, alpha: 1)
        }
        if style.script != 0 {
            RunStyle.raise(&result)
            result[.superscript] = style.script
        }
        return result
    }

    private static func embedded(_ source: String) -> Data? {
        guard source.lowercased().hasPrefix("data:image/"), let comma = source.firstIndex(of: ","),
              source[..<comma].lowercased().hasSuffix(";base64") else { return nil }
        return Data(base64Encoded: String(source[source.index(after: comma)...]).removingPercentEncoding ?? "", options: .ignoreUnknownCharacters)
    }
}
