import AppKit

/// Schreibt aufgeräumtes HTML mit eingebetteten Bildern. Apples Schreiber verweist auf Bilddateien, die es nicht gibt.
struct HTMLWriter {
    private let baseFont: NSFont

    static func html(_ text: NSAttributedString, title: String) -> String {
        let writer = HTMLWriter(baseFont: dominantFont(text))
        let family = OfficeXML.escaped(writer.baseFont.familyName ?? "Helvetica").replacingOccurrences(of: "&quot;", with: "")
        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <title>\(OfficeXML.escaped(title))</title>
        <style>
        body { font-family: "\(family)", sans-serif; font-size: \(points(writer.baseFont.pointSize)); }
        table { border-collapse: collapse; }
        td { padding: 4px; vertical-align: top; }
        table.border td { border: 1px solid; }
        td > p { margin: 0; }
        img { max-width: 100%; }
        </style>
        </head>
        <body>
        \(writer.blocks(DocumentBlock.blocks(of: text)))</body>
        </html>

        """
    }

    /// Die Schrift, in der der meiste Text steht. Nur Abweichungen davon werden eigens angegeben.
    static func dominantFont(_ text: NSAttributedString) -> NSFont {
        var lengths: [NSFont: Int] = [:]
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let font = value as? NSFont else { return }
            let plain = NSFontManager.shared.convert(font, toNotHaveTrait: [.boldFontMask, .italicFontMask])
            lengths[plain, default: 0] += range.length
        }
        return lengths.max { ($0.value, $1.key.fontName) < ($1.value, $0.key.fontName) }?.key ?? .systemFont(ofSize: 12)
    }

    private static func points(_ size: CGFloat) -> String { "\((size * 10).rounded() / 10)pt".replacingOccurrences(of: ".0pt", with: "pt") }

    private func blocks(_ blocks: [DocumentBlock]) -> String {
        var result = "", index = 0
        while index < blocks.count {
            switch blocks[index] {
            case .table(let table):
                result += self.table(table)
                index += 1
            case .paragraph(let paragraph) where paragraph.lists.isEmpty:
                result += self.paragraph(paragraph)
                index += 1
            case .paragraph:
                var items: [DocumentBlock.Paragraph] = []
                while index < blocks.count, case .paragraph(let item) = blocks[index], !item.lists.isEmpty {
                    items.append(item)
                    index += 1
                }
                result += list(items[...], depth: 0)
            }
        }
        return result
    }

    private func paragraph(_ paragraph: DocumentBlock.Paragraph) -> String {
        let tag = paragraph.heading > 0 ? "h\(paragraph.heading)" : "p"
        var styles: [String] = []
        switch paragraph.style.alignment {
        case .center: styles.append("text-align: center")
        case .right: styles.append("text-align: right")
        case .justified: styles.append("text-align: justify")
        default: break
        }
        // Tabs und mehrere Leerzeichen fasst HTML sonst zu einem zusammen.
        let string = paragraph.content.string
        if string.contains("\t") || string.contains("  ") || string.hasPrefix(" ") { styles.append("white-space: pre-wrap") }
        let style = styles.isEmpty ? "" : " style=\"\(styles.joined(separator: "; "))\""
        let content = runs(paragraph.content, isHeading: paragraph.heading > 0)
        return "<\(tag)\(style)>\(content.isEmpty ? "<br>" : content)</\(tag)>\n"
    }

    /// Punkte mit gemeinsamer Liste auf dieser Ebene; tiefere Ebenen stehen im Punkt darüber.
    private func list(_ items: ArraySlice<DocumentBlock.Paragraph>, depth: Int) -> String {
        var result = "", index = items.startIndex
        while index < items.endIndex {
            let list = items[index].lists[min(depth, items[index].lists.count - 1)]
            let isOrdered = ListMarkers.isOrdered(list), tag = isOrdered ? "ol" : "ul"
            var attributes = ""
            if isOrdered {
                let format = list.markerFormat.rawValue, isUpper = format.contains("upper")
                if format.contains("roman") { attributes += " type=\"\(isUpper ? "I" : "i")\"" }
                if format.contains("alpha") || format.contains("latin") { attributes += " type=\"\(isUpper ? "A" : "a")\"" }
                if list.startingItemNumber > 1 { attributes += " start=\"\(list.startingItemNumber)\"" }
            }
            result += "<\(tag)\(attributes)>\n"
            var isOpen = false
            while index < items.endIndex, items[index].lists.count > depth, items[index].lists[depth] === list {
                let item = items[index]
                if item.lists.count > depth + 1 {
                    let start = index
                    while index < items.endIndex, items[index].lists.count > depth + 1, items[index].lists[depth] === list { index += 1 }
                    if !isOpen { result += "<li>" }
                    result += "\n" + self.list(items[start..<index], depth: depth + 1)
                    isOpen = true
                    continue
                }
                let content = runs(item.content, isHeading: false)
                if item.marker == nil, isOpen {
                    result += "<br>" + content
                } else {
                    result += (isOpen ? "</li>\n" : "") + "<li>" + content
                    isOpen = true
                }
                index += 1
            }
            result += (isOpen ? "</li>\n" : "") + "</\(tag)>\n"
        }
        return result
    }

    private func table(_ table: DocumentBlock.Table) -> String {
        var result = table.hasBorder ? "<table class=\"border\">\n" : "<table>\n"
        for row in table.rows {
            result += "<tr>"
            for cell in row {
                var attributes = ""
                if cell.block.columnSpan > 1 { attributes += " colspan=\"\(cell.block.columnSpan)\"" }
                if cell.block.rowSpan > 1 { attributes += " rowspan=\"\(cell.block.rowSpan)\"" }
                if let color = RunStyle.hex(cell.block.backgroundColor) { attributes += " style=\"background: #\(color)\"" }
                result += "<td\(attributes)>\(blocks(cell.blocks).trimmingCharacters(in: .newlines))</td>"
            }
            result += "</tr>\n"
        }
        return result + "</table>\n"
    }

    private func runs(_ content: NSAttributedString, isHeading: Bool) -> String {
        var result = ""
        content.enumerateAttributes(in: NSRange(location: 0, length: content.length)) { attributes, range, _ in
            if let attachment = attributes[.attachment] as? NSTextAttachment {
                guard let image = EmbeddedImage(attachment) else { return }
                result += "<img src=\"data:\(image.mimeType);base64,\(image.data.base64EncodedString())\" "
                    + "width=\"\(Int(image.size.width.rounded()))\" height=\"\(Int(image.size.height.rounded()))\" alt=\"\">"
                return
            }
            let style = RunStyle(attributes)
            var text = OfficeXML.escaped((content.string as NSString).substring(with: range)
                .replacingOccurrences(of: "\u{0C}", with: ""))
                .replacingOccurrences(of: "\u{2028}", with: "<br>")
            guard !text.isEmpty else { return }
            func wrap(_ tag: String, _ attributes: String = "") { text = "<\(tag)\(attributes)>\(text)</\(tag)>" }

            var styles: [String] = []
            if let color = style.color { styles.append("color: #\(color)") }
            if let color = style.background { styles.append("background: #\(color)") }
            if !isHeading, style.baseline == 0, abs(style.font.pointSize - baseFont.pointSize) > 0.4 {
                styles.append("font-size: \(Self.points(style.font.pointSize))")
            }
            if style.font.familyName != baseFont.familyName, let family = style.font.familyName {
                styles.append("font-family: '\(OfficeXML.escaped(family).replacingOccurrences(of: "'", with: ""))'")
            }
            if !styles.isEmpty { wrap("span", " style=\"\(styles.joined(separator: "; "))\"") }
            if style.baseline != 0 { wrap(style.baseline > 0 ? "sup" : "sub") }
            if style.isStruck { wrap("s") }
            if style.isUnderlined { wrap("u") }
            if style.isItalic { wrap("i") }
            if style.isBold, !isHeading { wrap("b") }
            // Skripte in Links könnten beim Öffnen der Datei laufen.
            if let link = style.link, !link.lowercased().hasPrefix("javascript:") { wrap("a", " href=\"\(OfficeXML.escaped(link))\"") }
            result += text
        }
        return result
    }
}

/// Reiner Text: Tabellen mit Tabs, Listen mit ihren Zeichen, ohne Bilder.
enum PlainTextWriter {
    static func text(_ content: NSAttributedString) -> String { text(DocumentBlock.blocks(of: content)) }

    private static func text(_ blocks: [DocumentBlock]) -> String {
        blocks.map { block in
            switch block {
            case .paragraph(let paragraph):
                let indent = String(repeating: "  ", count: max(paragraph.lists.count - 1, 0))
                let marker = paragraph.marker.map { $0 + " " } ?? (paragraph.lists.isEmpty ? "" : "  ")
                return indent + marker + plain(paragraph.content.string) + "\n"
            case .table(let table):
                return table.rows.map { row in
                    row.map { cell in
                        text(cell.blocks).trimmingCharacters(in: .newlines).replacingOccurrences(of: "\n", with: " ")
                    }.joined(separator: "\t") + "\n"
                }.joined()
            }
        }.joined()
    }

    private static func plain(_ string: String) -> String {
        string.replacingOccurrences(of: "\u{FFFC}", with: "").replacingOccurrences(of: "\u{0C}", with: "")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
    }
}

/// RTF über Apples Schreiber; er lässt Bilder weg, deshalb kommen sie nachträglich hinein.
enum RTFWriter {
    static func data(_ content: DocumentContent, pageSize: ConversionOptions.PageSize) throws -> Data {
        let text = NSMutableAttributedString(attributedString: content.text)
        var images: [(token: String, image: EmbeddedImage)] = []
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length), options: .reverse) { value, range, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            guard let image = EmbeddedImage(attachment) else { return text.deleteCharacters(in: range) }
            let token = "Bild\(id)N\(images.count)E"
            text.removeAttribute(.attachment, range: range)
            text.replaceCharacters(in: range, with: token)
            images.append((token, image))
        }
        RunStyle.scaleScripts(in: text, by: 1 / RunStyle.scriptScale)
        let size = content.pageSize(pageSize), margins = content.margins
        guard var data = text.rtf(from: NSRange(location: 0, length: text.length), documentAttributes: [
            .paperSize: size, .topMargin: margins.top, .leftMargin: margins.left,
            .bottomMargin: margins.bottom, .rightMargin: margins.right,
        ]) else { throw ConversionError.encodingFailed }
        for (token, image) in images {
            guard let range = data.range(of: Data(token.utf8)) else { throw ConversionError.encodingFailed }
            let hex = image.data.map { String(format: "%02x", $0) }.joined()
            let picture = "{\\pict\(image.isJPEG ? "\\jpegblip" : "\\pngblip")\\picw\(Int(image.pixels.width))\\pich\(Int(image.pixels.height))"
                + "\\picwgoal\(Int(image.size.width * 20))\\pichgoal\(Int(image.size.height * 20)) \(hex)}"
            data.replaceSubrange(range, with: Data(picture.utf8))
        }
        return data
    }
}
