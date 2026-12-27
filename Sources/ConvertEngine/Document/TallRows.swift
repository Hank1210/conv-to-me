import AppKit

/// Teilt Tabellenzeilen, die höher als eine Seite sind, in mehrere Zeilen auf.
enum TallRows {
    struct Row {
        let table: NSTextTable
        let index: Int
        /// Innere Breite je Startspalte.
        var widths: [Int: CGFloat] = [:]
    }

    /// Die äußerste Tabellenzelle, in der das Zeichen steht.
    static func block(_ text: NSAttributedString, at index: Int) -> NSTextTableBlock? {
        let style = text.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle
        return style?.textBlocks.lazy.compactMap { $0 as? NSTextTableBlock }.first
    }

    static func split(_ rows: [Row], in text: NSMutableAttributedString, height: CGFloat, unwrapping: Bool) {
        var cells: [(range: NSRange, block: NSTextTableBlock)] = [], position = 0
        while position < text.length {
            let range = (text.string as NSString).paragraphRange(for: NSRange(location: position, length: 0))
            position = NSMaxRange(range)
            guard let block = block(text, at: range.location), rows.contains(where: { $0.table === block.table }) else { continue }
            if let last = cells.last, NSMaxRange(last.range) == range.location, last.block.table === block.table,
               last.block.startingRow == block.startingRow, last.block.startingColumn == block.startingColumn {
                cells[cells.count - 1].range = NSUnionRange(last.range, range)
            } else {
                cells.append((range, block))
            }
        }
        // Von hinten, damit die vorderen Bereiche gültig bleiben.
        for table in Dictionary(grouping: cells, by: { ObjectIdentifier($0.block.table) }).values
            .sorted(by: { $0[0].range.location > $1[0].range.location }) {
            let tall = rows.filter { $0.table === table[0].block.table }
            let whole = NSUnionRange(table[0].range, table[table.count - 1].range)
            // Über mehrere Zeilen verbundene Zellen lassen sich nicht mitteilen.
            let isSpanned = table.contains { cell in
                cell.block.rowSpan > 1 && tall.contains {
                    (cell.block.startingRow..<(cell.block.startingRow + cell.block.rowSpan)).contains($0.index)
                }
            }
            text.replaceCharacters(in: whole, with: unwrapping || isSpanned
                ? unwrapped(text.attributedSubstring(from: whole))
                : rebuilt(table, tall: tall, of: text, height: height))
        }
    }

    private static func unwrapped(_ text: NSAttributedString) -> NSAttributedString {
        replacingBlock(in: text, with: nil)
    }

    private static func rebuilt(_ cells: [(range: NSRange, block: NSTextTableBlock)], tall: [Row],
                                of text: NSAttributedString, height: CGFloat) -> NSAttributedString {
        let old = cells[0].block.table
        let table = NSTextTable()
        table.numberOfColumns = old.numberOfColumns
        table.collapsesBorders = old.collapsesBorders
        table.hidesEmptyCells = old.hidesEmptyCells
        table.layoutAlgorithm = old.layoutAlgorithm

        let result = NSMutableAttributedString()
        var added = 0
        for (row, places) in Dictionary(grouping: cells, by: \.block.startingRow).sorted(by: { $0.key < $1.key }) {
            let widths = tall.first { $0.index == row }?.widths
            let parts = places.map { place -> [NSAttributedString] in
                let content = text.attributedSubstring(from: place.range)
                guard let width = widths?[place.block.startingColumn], width > 1 else { return [content] }
                return pieces(unwrapped(content), width: width, height: height)
            }
            let count = parts.map(\.count).max() ?? 1
            for index in 0..<count {
                for (place, parts) in zip(places, parts) {
                    let block = copy(place.block, table: table, row: row + added + index)
                    let style = NSMutableParagraphStyle()
                    style.textBlocks = [block]
                    let piece = index < parts.count ? parts[index] : NSAttributedString(string: "\n", attributes: [.paragraphStyle: style])
                    result.append(count == 1 || index >= parts.count
                        ? replacingBlock(in: piece, with: block) : addingBlock(block, to: piece))
                }
            }
            added += count - 1
        }
        return result
    }

    /// Setzt den Zellinhalt für sich und nimmt, was jeweils auf eine Seite passt.
    private static func pieces(_ content: NSAttributedString, width: CGFloat, height: CGFloat) -> [NSAttributedString] {
        let storage = NSTextStorage(attributedString: content), layout = NSLayoutManager()
        layout.usesFontLeading = true
        storage.addLayoutManager(layout)
        var result: [NSAttributedString] = [], position = 0
        while position < storage.length {
            let container = NSTextContainer(size: CGSize(width: width, height: height))
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            let range = layout.characterRange(forGlyphRange: layout.glyphRange(for: container), actualGlyphRange: nil)
            guard NSMaxRange(range) > position else {
                result.append(storage.attributedSubstring(from: NSRange(location: position, length: storage.length - position)))
                break
            }
            let piece = NSMutableAttributedString(attributedString: storage.attributedSubstring(
                from: NSRange(location: position, length: NSMaxRange(range) - position)))
            // Mitten im Absatz geteilt: Der Rest beginnt ohne Einzug und ohne Abstand.
            if position > 0, (storage.string as NSString).character(at: position - 1) != 10 {
                let first = (piece.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0))
                if let style = (piece.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?
                    .mutableCopy() as? NSMutableParagraphStyle {
                    style.firstLineHeadIndent = style.headIndent
                    style.paragraphSpacingBefore = 0
                    piece.addAttribute(.paragraphStyle, value: style, range: first)
                }
            }
            position = NSMaxRange(range)
            if !piece.string.hasSuffix("\n") {
                piece.append(NSAttributedString(string: "\n", attributes: piece.attributes(at: piece.length - 1, effectiveRange: nil)
                    .filter { $0.key != .attachment && $0.key != .link }))
            }
            result.append(piece)
        }
        return result
    }

    private static func copy(_ block: NSTextTableBlock, table: NSTextTable, row: Int) -> NSTextTableBlock {
        let new = NSTextTableBlock(table: table, startingRow: row, rowSpan: block.rowSpan,
                                   startingColumn: block.startingColumn, columnSpan: block.columnSpan)
        new.setContentWidth(block.contentWidth, type: block.contentWidthValueType)
        new.backgroundColor = block.backgroundColor
        new.verticalAlignment = block.verticalAlignment
        for edge in [NSRectEdge.minX, .minY, .maxX, .maxY] {
            for layer in [NSTextBlock.Layer.padding, .border, .margin] {
                new.setWidth(block.width(for: layer, edge: edge), type: block.widthValueType(for: layer, edge: edge),
                             for: layer, edge: edge)
            }
            new.setBorderColor(block.borderColor(for: edge), for: edge)
        }
        return new
    }

    /// Tauscht die äußerste Zelle aus; `nil` entfernt sie. Verschachtelte Tabellen bleiben.
    private static func replacingBlock(in text: NSAttributedString, with block: NSTextTableBlock?) -> NSAttributedString {
        changingBlocks(in: text) { blocks in
            guard let index = blocks.firstIndex(where: { $0 is NSTextTableBlock }) else { return }
            if let block { blocks[index] = block } else { blocks.remove(at: index) }
        }
    }

    private static func addingBlock(_ block: NSTextTableBlock, to text: NSAttributedString) -> NSAttributedString {
        changingBlocks(in: text) { $0.insert(block, at: 0) }
    }

    private static func changingBlocks(in text: NSAttributedString, _ change: (inout [NSTextBlock]) -> Void) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: text)
        result.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: result.length)) { value, range, _ in
            let style = (value as? NSParagraphStyle ?? .default).mutableCopy() as! NSMutableParagraphStyle
            var blocks = style.textBlocks
            change(&blocks)
            style.textBlocks = blocks
            result.addAttribute(.paragraphStyle, value: style, range: range)
        }
        return result
    }
}
