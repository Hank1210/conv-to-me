import AppKit

/// Gliederung eines Dokuments in Absätze, Listen und Tabellen. Grundlage aller Ausgaben außer PDF und RTF.
enum DocumentBlock {
    struct Paragraph {
        /// Ohne Zeilenende und ohne Listenzeichen.
        let content: NSAttributedString
        let style: NSParagraphStyle
        /// Von außen nach innen; leer außerhalb von Listen.
        let lists: [NSTextList]
        /// `nil` bei weiteren Absätzen desselben Listenpunkts.
        let marker: String?
        let quoteLevel: Int
        let isRule: Bool
        let isCodeBlock: Bool

        /// Durchgehend in Schreibmaschinenschrift, wie es für Programmcode üblich ist.
        var isMonospaced: Bool {
            guard content.length > 0, !content.string.allSatisfy(\.isWhitespace) else { return false }
            var result = true
            content.enumerateAttributes(in: NSRange(location: 0, length: content.length)) { attributes, _, stop in
                guard attributes[.attachment] != nil || (attributes[.font] as? NSFont)?.isFixedPitch != true else { return }
                result = false
                stop.pointee = true
            }
            return result
        }

        /// 0 heißt Fließtext, 1 … 6 Überschrift.
        var heading: Int { min(max(style.headerLevel, 0), 6) }
    }

    struct Cell {
        let block: NSTextTableBlock
        let blocks: [DocumentBlock]
    }

    struct Table {
        /// In Lesereihenfolge. Durch verbundene Zellen verdeckte Plätze fehlen.
        let cells: [Cell]
        /// Dieselben Zellen nach der Zeile, in der sie beginnen, von links nach rechts.
        let rows: [[Cell]]
        let columnCount: Int

        init(cells: [Cell]) {
            self.cells = cells
            columnCount = cells.map { $0.block.startingColumn + $0.block.columnSpan }.max() ?? 0
            var rows = Array(repeating: [Cell](), count: cells.map { $0.block.startingRow + $0.block.rowSpan }.max() ?? 0)
            for cell in cells { rows[cell.block.startingRow].append(cell) }
            self.rows = rows.map { $0.sorted { $0.block.startingColumn < $1.block.startingColumn } }
        }

        var hasBorder: Bool {
            cells.contains { cell in
                [NSRectEdge.minX, .maxX, .minY, .maxY].contains { cell.block.width(for: .border, edge: $0) > 0 }
            }
        }
    }

    case paragraph(Paragraph)
    case table(Table)

    static func blocks(of text: NSAttributedString) -> [DocumentBlock] {
        let string = text.string as NSString
        var ranges: [NSRange] = [], position = 0
        while position < string.length {
            let range = string.paragraphRange(for: NSRange(location: position, length: 0))
            ranges.append(range)
            position = NSMaxRange(range)
        }
        return group(ranges[...], of: text, depth: 0)
    }

    private static func style(_ text: NSAttributedString, _ range: NSRange) -> NSParagraphStyle {
        text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle ?? .default
    }

    private static func group(_ ranges: ArraySlice<NSRange>, of text: NSAttributedString, depth: Int) -> [DocumentBlock] {
        func tableBlock(_ range: NSRange) -> NSTextTableBlock? {
            let blocks = style(text, range).textBlocks.compactMap { $0 as? NSTextTableBlock }
            return blocks.count > depth ? blocks[depth] : nil
        }
        var result: [DocumentBlock] = [], index = ranges.startIndex
        while index < ranges.endIndex {
            guard let first = tableBlock(ranges[index]) else {
                result.append(.paragraph(paragraph(text, ranges[index])))
                index += 1
                continue
            }
            // Zellen anhand ihrer Position; Absätze einer Zelle folgen direkt aufeinander.
            var cells: [Cell] = []
            while index < ranges.endIndex, let block = tableBlock(ranges[index]), block.table === first.table {
                let start = index
                while index < ranges.endIndex, let next = tableBlock(ranges[index]), next.table === first.table,
                      next.startingRow == block.startingRow, next.startingColumn == block.startingColumn { index += 1 }
                cells.append(Cell(block: block, blocks: group(ranges[start..<index], of: text, depth: depth + 1)))
            }
            result.append(.table(Table(cells: cells)))
        }
        return result
    }

    private static func paragraph(_ text: NSAttributedString, _ range: NSRange) -> Paragraph {
        let content = NSMutableAttributedString(attributedString: text.attributedSubstring(from: range))
        while let last = content.string.unicodeScalars.last, ["\n", "\r", "\u{2029}"].contains(last) {
            content.deleteCharacters(in: NSRange(location: content.length - 1, length: 1))
        }
        let style = style(text, range)
        var marker: String?
        if !style.textLists.isEmpty, let found = ListMarkers.marker(in: content.string) {
            marker = found.trimmingCharacters(in: .whitespaces)
            content.deleteCharacters(in: NSRange(location: 0, length: (found as NSString).length))
        }
        return Paragraph(content: content, style: style, lists: style.textLists, marker: marker,
                         quoteLevel: text.attribute(.quoteLevel, at: range.location, effectiveRange: nil) as? Int ?? 0,
                         isRule: text.attribute(.isRule, at: range.location, effectiveRange: nil) as? Bool ?? false,
                         isCodeBlock: text.attribute(.codeBlock, at: range.location, effectiveRange: nil) != nil)
    }
}

/// Listenzeichen stehen als Text im Absatz: Tab, Zeichen, Tab.
enum ListMarkers {
    static func marker(in paragraph: String) -> String? {
        guard paragraph.hasPrefix("\t"), let end = paragraph.dropFirst().firstIndex(of: "\t") else { return nil }
        return String(paragraph[...end])
    }

    /// Die Leser für RTF und ODT lassen die Zeichen weg, der für HTML schreibt „1“ statt „1.“.
    static func normalized(_ text: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: text)
        var items: [(range: NSRange, style: NSParagraphStyle, marker: String?)] = [], position = 0
        while position < result.length {
            let range = (result.string as NSString).paragraphRange(for: NSRange(location: position, length: 0))
            position = NSMaxRange(range)
            guard let style = result.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle,
                  !style.textLists.isEmpty else { continue }
            items.append((range, style, marker(in: (result.string as NSString).substring(with: range))))
        }
        // Gibt es irgendwo Zeichen, dann sind Absätze ohne eines die Fortsetzung eines Punkts.
        let hasMarkers = items.contains { $0.marker != nil }
        var numbers: [ObjectIdentifier: Int] = [:]
        var changes: [(range: NSRange, style: NSParagraphStyle, marker: String)] = []
        for item in items where item.marker != nil || !hasMarkers {
            let list = item.style.textLists.last!, id = ObjectIdentifier(list)
            let shown = list.markerFormat.rawValue.contains("decimal")
                ? item.marker.flatMap { Int($0.trimmingCharacters(in: CharacterSet.decimalDigits.inverted)) } : nil
            let number = shown ?? numbers[id].map { $0 + 1 } ?? max(list.startingItemNumber, 1)
            numbers[id] = number
            changes.append((item.range, item.style, markerText(list, number)))
        }
        for change in changes.reversed() {
            let old = marker(in: (result.string as NSString).substring(with: change.range)) ?? ""
            var attributes = result.attributes(at: change.range.location, effectiveRange: nil)
            for key in [NSAttributedString.Key.link, .attachment, .underlineStyle, .strikethroughStyle] { attributes[key] = nil }
            let style = change.style.mutableCopy() as! NSMutableParagraphStyle
            let depth = CGFloat(style.textLists.count)
            setIndent(style, marker: depth * 24 - 12, text: depth * 24)
            attributes[.paragraphStyle] = style
            result.addAttribute(.paragraphStyle, value: style, range: change.range)
            result.replaceCharacters(in: NSRange(location: change.range.location, length: (old as NSString).length),
                                     with: NSAttributedString(string: "\t\(change.marker)\t", attributes: attributes))
        }
        return result
    }

    static func setIndent(_ style: NSMutableParagraphStyle, marker: CGFloat, text: CGFloat) {
        style.firstLineHeadIndent = 0
        style.headIndent = text
        style.tabStops = [NSTextTab(textAlignment: .left, location: max(marker, 1)),
                          NSTextTab(textAlignment: .left, location: max(text, 2))]
    }

    private static func markerText(_ list: NSTextList, _ number: Int) -> String {
        let marker = list.marker(forItemNumber: number)
        return isOrdered(list) && marker.last?.isLetterOrDigit == true ? marker + "." : marker
    }

    static func isOrdered(_ list: NSTextList) -> Bool {
        ["decimal", "alpha", "latin", "roman", "hex", "octal"].contains { list.markerFormat.rawValue.contains($0) }
    }
}

private extension Character {
    var isLetterOrDigit: Bool { isLetter || isNumber }
}

/// Zeichenformat eines Textabschnitts, wie es die Ausgaben brauchen.
struct RunStyle {
    let font: NSFont
    let isBold: Bool, isItalic: Bool, isUnderlined: Bool, isStruck: Bool
    /// > 0 hoch-, < 0 tiefgestellt.
    let baseline: Int
    /// Sechs Hexziffern; `nil` bei Schwarz oder ohne Angabe.
    let color: String?
    let background: String?
    let link: String?

    /// Hoch- und tiefgestellter Text ist im Attributtext schon verkleinert. DOCX und RTF erwarten die volle Größe.
    static let scriptScale: CGFloat = 0.65
    var nominalSize: CGFloat { baseline == 0 ? font.pointSize : font.pointSize / Self.scriptScale }

    static func raise(_ attributes: inout [NSAttributedString.Key: Any]) {
        attributes[.superscript] = 1
        if let font = attributes[.font] as? NSFont {
            attributes[.font] = NSFont(descriptor: font.fontDescriptor, size: font.pointSize * scriptScale)
        }
    }

    /// Ändert die Schriftgröße aller hoch- und tiefgestellten Stellen.
    static func scaleScripts(in text: NSMutableAttributedString, by factor: CGFloat) {
        text.enumerateAttribute(.superscript, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let value = value as? Int, value != 0 else { return }
            text.enumerateAttribute(.font, in: range) { font, range, _ in
                guard let font = font as? NSFont else { return }
                text.addAttribute(.font, value: NSFont(descriptor: font.fontDescriptor, size: font.pointSize * factor) ?? font, range: range)
            }
        }
    }

    init(_ attributes: [NSAttributedString.Key: Any]) {
        font = attributes[.font] as? NSFont ?? .systemFont(ofSize: 12)
        let traits = font.fontDescriptor.symbolicTraits
        isBold = traits.contains(.bold)
        isItalic = traits.contains(.italic)
        switch attributes[.link] {
        case let url as URL: link = url.relativeString
        case let string as String: link = string
        default: link = nil
        }
        // Unterstreichung und Farbe gehören bei Links zur üblichen Darstellung.
        isUnderlined = link == nil && (attributes[.underlineStyle] as? Int ?? 0) != 0
        isStruck = (attributes[.strikethroughStyle] as? Int ?? 0) != 0
        let offset = attributes[.baselineOffset] as? CGFloat ?? 0
        baseline = attributes[.superscript] as? Int ?? (offset > 0 ? 1 : offset < 0 ? -1 : 0)
        let color = Self.hex(attributes[.foregroundColor] as? NSColor)
        self.color = link != nil || color == "000000" ? nil : color
        background = Self.hex(attributes[.backgroundColor] as? NSColor)
    }

    static func hex(_ color: NSColor?) -> String? {
        guard let color = color?.usingColorSpace(.sRGB), color.alphaComponent > 0 else { return nil }
        return [color.redComponent, color.greenComponent, color.blueComponent]
            .map { String(format: "%02X", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
    }

    static func color(hex: String) -> NSColor? {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
}
