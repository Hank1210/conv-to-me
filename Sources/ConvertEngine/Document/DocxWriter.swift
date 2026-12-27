import AppKit

/// Schreibt DOCX mit echten Überschriften, Listen, Tabellen, Links und Bildern. Apples Schreiber macht daraus Text.
struct DocxWriter {
    private var relations: [String] = []
    private var media: [(name: String, content: Data)] = []
    private var links: [String: String] = [:]
    /// Eine Nummerierung je äußerer Liste, mit den Listen der tieferen Ebenen.
    private var numberings: [[Int: NSTextList]] = []
    private var numberingIDs: [ObjectIdentifier: Int] = [:]

    static func data(_ content: DocumentContent, pageSize: ConversionOptions.PageSize) -> Data {
        var writer = DocxWriter()
        return writer.archive(content, pageSize)
    }

    private static let namespaces = """
    xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
    xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" \
    xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" \
    xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" \
    xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"
    """
    private static let relationTypes = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"

    private mutating func archive(_ content: DocumentContent, _ pageSize: ConversionOptions.PageSize) -> Data {
        relations = [relation(1, "styles", "styles.xml"), relation(2, "numbering", "numbering.xml")]
        let body = blocks(DocumentBlock.blocks(of: content.text))
        let size = content.pageSize(pageSize), margins = content.margins
        let twips = { (value: CGFloat) in Int((value * 20).rounded()) }
        let section = "<w:sectPr><w:pgSz w:w=\"\(twips(size.width))\" w:h=\"\(twips(size.height))\""
            + (content.isLandscape ? " w:orient=\"landscape\"" : "") + "/><w:pgMar w:top=\"\(twips(margins.top))\" "
            + "w:right=\"\(twips(margins.right))\" w:bottom=\"\(twips(margins.bottom))\" w:left=\"\(twips(margins.left))\" "
            + "w:header=\"708\" w:footer=\"708\" w:gutter=\"0\"/></w:sectPr>"
        let types = [("document", "document.main"), ("styles", "styles"), ("numbering", "numbering")].map {
            "<Override PartName=\"/word/\($0).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.\($1)+xml\"/>"
        }.joined()

        let files: [(String, String)] = [
            ("[Content_Types].xml", "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
                + "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
                + "<Default Extension=\"xml\" ContentType=\"application/xml\"/><Default Extension=\"png\" ContentType=\"image/png\"/>"
                + "<Default Extension=\"jpg\" ContentType=\"image/jpeg\"/>\(types)</Types>"),
            ("_rels/.rels", relationships([relation(1, "officeDocument", "word/document.xml")])),
            ("word/_rels/document.xml.rels", relationships(relations)),
            ("word/document.xml", "<w:document \(Self.namespaces)><w:body>\(body)\(section)</w:body></w:document>"),
            ("word/styles.xml", Self.styles), ("word/numbering.xml", numbering),
        ]
        let header = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        return ZipArchive.archive(files.map { ($0, Data((header + $1).utf8)) } + media)
    }

    private func relation(_ id: Int, _ type: String, _ target: String, isExternal: Bool = false) -> String {
        "<Relationship Id=\"rId\(id)\" Type=\"\(Self.relationTypes)\(type)\" Target=\"\(OfficeXML.escaped(target))\""
            + (isExternal ? " TargetMode=\"External\"/>" : "/>")
    }

    private func relationships(_ items: [String]) -> String {
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\(items.joined())</Relationships>"
    }

    // MARK: Inhalt

    private mutating func blocks(_ blocks: [DocumentBlock]) -> String {
        var result = ""
        for (index, block) in blocks.enumerated() {
            switch block {
            case .paragraph(let paragraph): result += self.paragraph(paragraph)
            case .table(let table):
                result += self.table(table)
                // Word verschmilzt aufeinanderfolgende Tabellen und verlangt am Ende einer Zelle einen Absatz.
                if index + 1 == blocks.count { result += "<w:p/>" }
                else if case .table = blocks[index + 1] { result += "<w:p/>" }
            }
        }
        return result
    }

    private mutating func paragraph(_ paragraph: DocumentBlock.Paragraph) -> String {
        let style = paragraph.style
        let twips = { (value: CGFloat) in Int((value * 20).rounded()) }
        // Die Reihenfolge der Angaben ist in Word vorgeschrieben.
        var properties = ""
        if paragraph.heading > 0 {
            properties += "<w:pStyle w:val=\"Heading\(paragraph.heading)\"/>"
        } else if !paragraph.lists.isEmpty, paragraph.marker == nil {
            // Daran erkennt der Leser, dass der Absatz noch zum Punkt davor gehört.
            properties += "<w:pStyle w:val=\"ListContinue\(min(paragraph.lists.count, 5))\"/>"
        } else if paragraph.quoteLevel > 0 {
            properties += "<w:pStyle w:val=\"Quote\(min(paragraph.quoteLevel, 5))\"/>"
        }
        var left = style.headIndent, first = style.firstLineHeadIndent - style.headIndent
        if !paragraph.lists.isEmpty {
            let level = min(paragraph.lists.count - 1, 8)
            // Weitere Absätze eines Punkts stehen eingerückt, aber ohne Zeichen.
            if paragraph.marker != nil {
                properties += "<w:numPr><w:ilvl w:val=\"\(level)\"/><w:numId w:val=\"\(numberingID(paragraph.lists, level: level))\"/></w:numPr>"
            }
            left = CGFloat(level + 1) * 36
            first = paragraph.marker == nil ? 0 : -18
        }
        if paragraph.isRule {
            properties += "<w:pBdr><w:bottom w:val=\"single\" w:sz=\"6\" w:space=\"1\" w:color=\"B3B3B3\"/></w:pBdr>"
        }
        if paragraph.isCodeBlock { properties += "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"F2F2F5\"/>" }
        if paragraph.lists.isEmpty, !style.tabStops.isEmpty, style.tabStops.count < 12 {
            properties += "<w:tabs>" + style.tabStops.map { tab in
                let kind = tab.alignment == .right ? "right" : tab.alignment == .center ? "center" : "left"
                return "<w:tab w:val=\"\(kind)\" w:pos=\"\(twips(tab.location))\"/>"
            }.joined() + "</w:tabs>"
        }
        var spacing = "w:before=\"\(twips(style.paragraphSpacingBefore))\" w:after=\"\(twips(style.paragraphSpacing))\""
        if style.maximumLineHeight > 0 {
            spacing += " w:line=\"\(twips(style.maximumLineHeight))\" w:lineRule=\"exact\""
        } else if style.minimumLineHeight > 0 {
            spacing += " w:line=\"\(twips(style.minimumLineHeight))\" w:lineRule=\"atLeast\""
        } else if style.lineHeightMultiple > 0 {
            spacing += " w:line=\"\(Int((style.lineHeightMultiple * 240).rounded()))\" w:lineRule=\"auto\""
        }
        properties += "<w:spacing \(spacing)/>"
        if left != 0 || first != 0 || style.tailIndent < 0 {
            properties += "<w:ind w:left=\"\(twips(left))\" w:right=\"\(twips(max(-style.tailIndent, 0)))\" "
                + (first < 0 ? "w:hanging=\"\(twips(-first))\"/>" : "w:firstLine=\"\(twips(first))\"/>")
        }
        switch style.alignment {
        case .center: properties += "<w:jc w:val=\"center\"/>"
        case .right: properties += "<w:jc w:val=\"right\"/>"
        case .justified: properties += "<w:jc w:val=\"both\"/>"
        default: break
        }
        return "<w:p><w:pPr>\(properties)</w:pPr>\(runs(paragraph.content))</w:p>"
    }

    private mutating func numberingID(_ lists: [NSTextList], level: Int) -> Int {
        let list = lists[lists.count - 1]
        if let own = numberingIDs[ObjectIdentifier(list)] { return own }
        let id = numberingIDs[ObjectIdentifier(lists[0])] ?? {
            numberings.append([:])
            return numberings.count
        }()
        numberingIDs[ObjectIdentifier(lists[0])] = id
        if let known = numberings[id - 1][level], known !== list, known.markerFormat != list.markerFormat
            || known.startingItemNumber != list.startingItemNumber {
            // Eine andere Zählweise auf derselben Ebene braucht eine eigene Nummerierung.
            numberings.append([level: list])
            numberingIDs[ObjectIdentifier(list)] = numberings.count
            return numberings.count
        }
        numberings[id - 1][level] = list
        numberingIDs[ObjectIdentifier(list)] = id
        return id
    }

    private mutating func runs(_ content: NSAttributedString) -> String {
        var result = ""
        content.enumerateAttributes(in: NSRange(location: 0, length: content.length)) { attributes, range, _ in
            let style = RunStyle(attributes)
            if let attachment = attributes[.attachment] as? NSTextAttachment {
                if let image = EmbeddedImage(attachment) { result += picture(image) }
                return
            }
            let run = "<w:r><w:rPr>\(properties(style))</w:rPr>\(text((content.string as NSString).substring(with: range)))</w:r>"
            guard let link = style.link else { result += run; return }
            if links[link] == nil {
                relations.append(relation(relations.count + 1, "hyperlink", link, isExternal: true))
                links[link] = "rId\(relations.count)"
            }
            result += "<w:hyperlink r:id=\"\(links[link]!)\">\(run)</w:hyperlink>"
        }
        return result
    }

    private func properties(_ style: RunStyle) -> String {
        // Menlo gibt es nur auf dem Mac, Consolas bringt Word überall mit.
        let family = style.font.familyName ?? "Helvetica"
        let font = OfficeXML.escaped(family == "Menlo" ? "Consolas" : family)
        var result = style.link == nil ? "" : "<w:rStyle w:val=\"Hyperlink\"/>"
        result += "<w:rFonts w:ascii=\"\(font)\" w:hAnsi=\"\(font)\" w:cs=\"\(font)\"/>"
        // Ausdrücklich, weil die Vorlagen der Überschriften fett sind.
        result += style.isBold ? "<w:b/>" : "<w:b w:val=\"0\"/>"
        if style.isItalic { result += "<w:i/>" }
        if style.isStruck { result += "<w:strike/>" }
        if let color = style.color { result += "<w:color w:val=\"\(color)\"/>" }
        result += "<w:sz w:val=\"\(Int((style.nominalSize * 2).rounded()))\"/>"
        if style.isUnderlined { result += "<w:u w:val=\"single\"/>" }
        if let color = style.background { result += "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(color)\"/>" }
        if style.baseline != 0 { result += "<w:vertAlign w:val=\"\(style.baseline > 0 ? "superscript" : "subscript")\"/>" }
        return result
    }

    private func text(_ string: String) -> String {
        var result = "", part = ""
        func flush() {
            if !part.isEmpty { result += "<w:t xml:space=\"preserve\">\(OfficeXML.escaped(part))</w:t>" }
            part = ""
        }
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\t": flush(); result += "<w:tab/>"
            case "\u{2028}", "\u{0B}", "\n": flush(); result += "<w:br/>"
            case "\u{0C}": flush(); result += "<w:br w:type=\"page\"/>"
            default: part.unicodeScalars.append(scalar)
            }
        }
        flush()
        return result
    }

    private mutating func picture(_ image: EmbeddedImage) -> String {
        let number = media.count + 1, name = "image\(number).\(image.fileExtension)"
        media.append(("word/media/\(name)", image.data))
        relations.append(relation(relations.count + 1, "image", "media/\(name)"))
        // Breiter als der Satzspiegel darf ein Bild nicht werden.
        let scale = min(1, 480 / image.size.width)
        let extent = "cx=\"\(Int(image.size.width * scale * 12700))\" cy=\"\(Int(image.size.height * scale * 12700))\""
        return "<w:r><w:drawing><wp:inline distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\"><wp:extent \(extent)/>"
            + "<wp:docPr id=\"\(number)\" name=\"\(name)\"/><a:graphic>"
            + "<a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><pic:pic><pic:nvPicPr>"
            + "<pic:cNvPr id=\"\(number)\" name=\"\(name)\"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill>"
            + "<a:blip r:embed=\"rId\(relations.count)\"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr>"
            + "<a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext \(extent)/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom>"
            + "</pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>"
    }

    private mutating func table(_ table: DocumentBlock.Table) -> String {
        // Spaltenbreiten aus Zellen, die nur eine Spalte füllen; sonst gleichmäßig.
        var widths = Array(repeating: 9000 / max(table.columnCount, 1), count: table.columnCount)
        for cell in table.cells where cell.block.columnSpan == 1 && cell.block.contentWidthValueType == .absoluteValueType
            && cell.block.contentWidth > 1 {
            widths[cell.block.startingColumn] = Int(cell.block.contentWidth * 20) + 200
        }
        let edges = ["top", "left", "bottom", "right", "insideH", "insideV"]
        let borders = table.hasBorder
            ? "<w:tblBorders>" + edges.map { "<w:\($0) w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"auto\"/>" }.joined() + "</w:tblBorders>"
            : ""
        var result = "<w:tbl><w:tblPr><w:tblW w:w=\"0\" w:type=\"auto\"/>\(borders)</w:tblPr><w:tblGrid>"
            + widths.map { "<w:gridCol w:w=\"\($0)\"/>" }.joined() + "</w:tblGrid>"
        // Zellen, die von weiter oben hereinragen, je Spalte.
        var open: [Int: DocumentBlock.Cell] = [:]
        for row in table.rows.indices {
            open = open.filter { $0.value.block.startingRow + $0.value.block.rowSpan > row }
            for cell in table.rows[row] { open[cell.block.startingColumn] = cell }
            result += "<w:tr>"
            var column = 0
            while column < table.columnCount {
                let cell = open[column]
                let end = cell.map { min($0.block.startingColumn + $0.block.columnSpan, table.columnCount) } ?? column + 1
                var properties = "<w:tcW w:w=\"\(widths[column..<end].reduce(0, +))\" w:type=\"dxa\"/>"
                if end - column > 1 { properties += "<w:gridSpan w:val=\"\(end - column)\"/>" }
                var content = "<w:p/>"
                if let cell {
                    let isStart = cell.block.startingRow == row
                    if cell.block.rowSpan > 1 { properties += isStart ? "<w:vMerge w:val=\"restart\"/>" : "<w:vMerge/>" }
                    if let fill = RunStyle.hex(cell.block.backgroundColor) {
                        properties += "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(fill)\"/>"
                    }
                    if isStart { content = blocks(cell.blocks) }
                }
                result += "<w:tc><w:tcPr>\(properties)</w:tcPr>\(content)</w:tc>"
                column = end
            }
            result += "</w:tr>"
        }
        return result + "</w:tbl>"
    }

    // MARK: Vorlagen

    private var numbering: String {
        let definitions = numberings.enumerated().map { index, lists in
            let levels = (0...8).map { level in
                let list = lists[level] ?? NSTextList(markerFormat: .disc, options: 0)
                let isOrdered = ListMarkers.isOrdered(list)
                let format = isOrdered ? Self.numberFormat(list) : "bullet"
                let start = max(list.startingItemNumber, 1)
                let text = isOrdered ? "%\(level + 1)" + Self.suffix(list) : ["•", "◦", "▪"][level % 3]
                return "<w:lvl w:ilvl=\"\(level)\"><w:start w:val=\"\(start)\"/><w:numFmt w:val=\"\(format)\"/>"
                    + "<w:lvlText w:val=\"\(text)\"/><w:lvlJc w:val=\"left\"/><w:pPr><w:ind w:left=\"\(720 * (level + 1))\" "
                    + "w:hanging=\"360\"/></w:pPr></w:lvl>"
            }.joined()
            return "<w:abstractNum w:abstractNumId=\"\(index)\"><w:multiLevelType w:val=\"hybridMultilevel\"/>\(levels)</w:abstractNum>"
        }.joined()
        let numbers = numberings.indices.map { "<w:num w:numId=\"\($0 + 1)\"><w:abstractNumId w:val=\"\($0)\"/></w:num>" }.joined()
        return "<w:numbering \(Self.namespaces)>\(definitions)\(numbers)</w:numbering>"
    }

    private static func numberFormat(_ list: NSTextList) -> String {
        let format = list.markerFormat.rawValue
        let isUpper = format.contains("upper")
        if format.contains("roman") { return isUpper ? "upperRoman" : "lowerRoman" }
        if format.contains("alpha") || format.contains("latin") { return isUpper ? "upperLetter" : "lowerLetter" }
        return "decimal"
    }

    private static func suffix(_ list: NSTextList) -> String {
        let rest = list.markerFormat.rawValue.split(separator: "}", omittingEmptySubsequences: false).last ?? ""
        return rest == ")" ? ")" : "."
    }

    private static let styles: String = {
        let headings = [(1, 32), (2, 26), (3, 24), (4, 22), (5, 22), (6, 22)].map { level, size in
            "<w:style w:type=\"paragraph\" w:styleId=\"Heading\(level)\"><w:name w:val=\"heading \(level)\"/>"
                + "<w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:qFormat/><w:pPr><w:keepNext/>"
                + "<w:outlineLvl w:val=\"\(level - 1)\"/></w:pPr><w:rPr><w:b/><w:sz w:val=\"\(size)\"/></w:rPr></w:style>"
        }.joined()
        let others = (1...5).map { level in
            let suffix = level == 1 ? "" : " \(level)"
            return "<w:style w:type=\"paragraph\" w:styleId=\"ListContinue\(level)\"><w:name w:val=\"List Continue\(suffix)\"/>"
                + "<w:basedOn w:val=\"Normal\"/><w:pPr><w:ind w:left=\"\(720 * level)\"/></w:pPr></w:style>"
                + "<w:style w:type=\"paragraph\" w:styleId=\"Quote\(level)\"><w:name w:val=\"Quote\(suffix)\"/>"
                + "<w:basedOn w:val=\"Normal\"/><w:qFormat/><w:pPr><w:pBdr><w:left w:val=\"single\" w:sz=\"18\" w:space=\"8\" "
                + "w:color=\"CCCCCC\"/></w:pBdr><w:ind w:left=\"\(360 * level)\"/></w:pPr></w:style>"
        }.joined()
        return "<w:styles \(namespaces)><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii=\"Helvetica\" w:hAnsi=\"Helvetica\"/>"
            + "<w:sz w:val=\"22\"/></w:rPr></w:rPrDefault></w:docDefaults><w:style w:type=\"paragraph\" w:default=\"1\" "
            + "w:styleId=\"Normal\"><w:name w:val=\"Normal\"/><w:qFormat/></w:style>\(headings)\(others)<w:style w:type=\"character\" "
            + "w:styleId=\"Hyperlink\"><w:name w:val=\"Hyperlink\"/><w:rPr><w:color w:val=\"0563C1\"/><w:u w:val=\"single\"/>"
            + "</w:rPr></w:style></w:styles>"
    }()
}
