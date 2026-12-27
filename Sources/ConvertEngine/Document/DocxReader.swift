import AppKit

/// Liest DOCX. Apples eigener Leser kennt keine Formatvorlagen: Überschriften, Nummerierung, Links und Bilder gingen
/// verloren. Hier fehlen bewusst Kommentare, gelöschter Text aus der Änderungsverfolgung und Diagramme.
final class DocxReader {
    private struct Style {
        /// Klein geschrieben; eingebaute Vorlagen heißen in jeder Sprache von Word gleich.
        let name: String
        let parent: String?
        let paragraph: OfficeElement?, run: OfficeElement?, table: OfficeElement?
    }

    private struct Level {
        var start = 1
        var format = "decimal", text = ""
        var paragraph: OfficeElement?
    }

    private struct Field {
        var instruction = ""
        var showsResult = false
    }

    private let archive: ZipArchive
    private let mainPart: String
    private var styles: [String: Style] = [:]
    private var defaultStyle: String?
    private var defaults: (paragraph: OfficeElement?, run: OfficeElement?)
    private var themeFonts: [String: String] = [:]
    private var levels: [String: [Int: Level]] = [:]
    /// Nummerierung → Definition und neue Startwerte je Ebene.
    private var numberings: [String: (definition: String, starts: [Int: Int])] = [:]

    // Zustand während des Lesens.
    private var relations: [String: String] = [:]
    private var partFolder = ""
    private var counters: [String: [Int: Int]] = [:]
    private var lists: [String: [Int: NSTextList]] = [:]
    private var usedNumberings = Set<String>()
    /// Listen des letzten Absatzes, falls er in einer stand.
    private var openLists: [NSTextList] = []
    private var fields: [Field] = []
    private var notes: [(kind: String, id: String)] = []
    /// Textfelder folgen auf den Absatz, in dem sie verankert sind.
    private var pendingBoxes: [OfficeElement] = []
    private var contentWidth: CGFloat = 480

    static func read(_ data: Data) throws -> DocumentContent {
        // Verschlüsselte Office-Dateien stecken in einem älteren Container statt in einem ZIP.
        if data.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) { throw ConversionError.passwordProtected }
        return try DocxReader(ZipArchive(data)).content()
    }

    private init(_ archive: ZipArchive) throws {
        self.archive = archive
        let roots = try Self.relations(archive, "_rels/.rels", folder: "", type: "officeDocument")
        mainPart = roots.first ?? "word/document.xml"
    }

    // MARK: Aufbau

    private static func relations(_ archive: ZipArchive, _ path: String, folder: String, type: String) throws -> [String] {
        guard let data = try archive.file(path) else { return [] }
        return try OfficeXML.root(data).all("Relationship")
            .filter { $0.value("Type")?.hasSuffix("/" + type) == true }
            .compactMap { $0.value("Target").map { resolve($0, in: folder) } }
    }

    private static func resolve(_ target: String, in folder: String) -> String {
        if target.hasPrefix("/") { return String(target.dropFirst()) }
        var parts = folder.split(separator: "/").map(String.init)
        for part in target.split(separator: "/") {
            if part == ".." { _ = parts.popLast() } else if part != "." { parts.append(String(part)) }
        }
        return parts.joined(separator: "/")
    }

    private func part(_ type: String) throws -> OfficeElement? {
        let folder = (mainPart as NSString).deletingLastPathComponent
        let path = try Self.relations(archive, relationsPath(mainPart), folder: folder, type: type).first
        guard let path, let data = try archive.file(path) else { return nil }
        return try OfficeXML.root(data)
    }

    private func relationsPath(_ part: String) -> String {
        let path = part as NSString
        return (path.deletingLastPathComponent as NSString)
            .appendingPathComponent("_rels/\(path.lastPathComponent).rels")
    }

    /// Stellt Verweise auf den Teil um, der gerade gelesen wird. Jeder Teil hat eigene.
    private func enter(_ part: String) throws {
        partFolder = (part as NSString).deletingLastPathComponent
        relations = [:]
        guard let data = try archive.file(relationsPath(part)) else { return }
        for relation in try OfficeXML.root(data).all("Relationship") {
            guard let id = relation.value("Id"), let target = relation.value("Target") else { continue }
            relations[id] = relation.value("TargetMode") == "External" ? target : Self.resolve(target, in: partFolder)
        }
    }

    private func content() throws -> DocumentContent {
        guard let data = try archive.file(mainPart), let body = try OfficeXML.root(data).first("body")
        else { throw ConversionError.unreadableSource }
        try loadStyles()
        try loadNumbering()

        var result = DocumentContent(text: NSAttributedString())
        let sections = body.all("p").compactMap { $0.first("pPr")?.first("sectPr") } + body.all("sectPr")
        if let section = sections.first { readPage(section, into: &result) }
        contentWidth = max(result.pageSize(.a4).width - result.margins.left - result.margins.right, 72)

        try enter(mainPart)
        let text = NSMutableAttributedString()
        try append(body.elements, to: text, blocks: [])
        try appendNotes(to: text)
        result.text = text

        // Kopf- und Fußzeilen gelten hier für das ganze Dokument, auch wenn es mehrere Abschnitte hat.
        result.hasOwnFirstPage = sections.first?.first("titlePg")?.isOn ?? false
        try enter(mainPart)
        let mainRelations = relations
        func furniture(_ name: String, _ kind: String) throws -> NSAttributedString? {
            let reference = sections.lazy.flatMap { $0.all(name) }.first { ($0.value("type") ?? "default") == kind }
            guard let path = reference?.value("id").flatMap({ mainRelations[$0] }), let data = try archive.file(path)
            else { return nil }
            try enter(path)
            let text = NSMutableAttributedString()
            try append(OfficeXML.root(data).elements, to: text, blocks: [])
            return text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
        }
        result.header = try furniture("headerReference", "default")
        result.footer = try furniture("footerReference", "default")
        if result.hasOwnFirstPage {
            result.firstHeader = try furniture("headerReference", "first")
            result.firstFooter = try furniture("footerReference", "first")
        }
        return result
    }

    private func readPage(_ section: OfficeElement, into result: inout DocumentContent) {
        if let size = section.first("pgSz"), let width = size.number("w"), let height = size.number("h") {
            result.isLandscape = width > height
        }
        guard let margins = section.first("pgMar") else { return }
        // Negativ heißt in Word „genau so viel“, begrenzt auf ein brauchbares Maß.
        func margin(_ name: String, _ standard: CGFloat) -> CGFloat {
            min(max(abs(margins.number(name).map { $0 / 20 } ?? standard), 14), 200)
        }
        result.margins = NSEdgeInsets(top: margin("top", 56.7), left: margin("left", 56.7),
                                      bottom: margin("bottom", 56.7), right: margin("right", 56.7))
        result.headerDistance = margin("header", 35)
        result.footerDistance = margin("footer", 35)
    }

    private func loadStyles() throws {
        for scheme in ["major", "minor"] {
            let font = try part("theme")?.descendant(scheme + "Font")?.first("latin")?.value("typeface")
            themeFonts[scheme] = font
        }
        guard let root = try part("styles") else { return }
        defaults = (root.first("docDefaults")?.first("pPrDefault")?.first("pPr"),
                    root.first("docDefaults")?.first("rPrDefault")?.first("rPr"))
        for style in root.all("style") {
            guard let id = style.value("styleId") else { continue }
            styles[id] = Style(name: style.first("name")?.value()?.lowercased() ?? "",
                               parent: style.first("basedOn")?.value(), paragraph: style.first("pPr"),
                               run: style.first("rPr"), table: style.first("tblPr"))
            if style.value("type") == "paragraph", let isDefault = style.value("default"), ["1", "true"].contains(isDefault) {
                defaultStyle = id
            }
        }
    }

    private func loadNumbering() throws {
        guard let root = try part("numbering") else { return }
        for definition in root.all("abstractNum") {
            guard let id = definition.value("abstractNumId") else { continue }
            for level in definition.all("lvl") {
                guard let index = level.number("ilvl") else { continue }
                levels[id, default: [:]][Int(index)] = Level(
                    start: Int(level.first("start")?.number() ?? 1), format: level.first("numFmt")?.value() ?? "decimal",
                    text: level.first("lvlText")?.value() ?? "", paragraph: level.first("pPr"))
            }
        }
        for number in root.all("num") {
            guard let id = number.value("numId"), let definition = number.first("abstractNumId")?.value() else { continue }
            var starts: [Int: Int] = [:]
            for change in number.all("lvlOverride") {
                if let level = change.number("ilvl"), let start = change.first("startOverride")?.number() {
                    starts[Int(level)] = Int(start)
                }
            }
            numberings[id] = (definition, starts)
        }
    }

    /// Von der Grundvorlage bis zur eigenen; bricht bei Kreisen ab.
    private func chain(_ id: String?) -> [Style] {
        var result: [Style] = [], next = id, seen = Set<String>()
        while let id = next, seen.insert(id).inserted, let style = styles[id] {
            result.insert(style, at: 0)
            next = style.parent
        }
        return result
    }

    // MARK: Blöcke

    private func append(_ elements: [OfficeElement], to text: NSMutableAttributedString, blocks: [NSTextBlock]) throws {
        for (index, element) in elements.enumerated() {
            switch element.localName {
            case "p":
                let next = index + 1 < elements.count && elements[index + 1].localName == "p" ? elements[index + 1] : nil
                try appendParagraph(element, next: next, to: text, blocks: blocks)
                let boxes = pendingBoxes
                pendingBoxes = []
                for box in boxes { try append(box.elements, to: text, blocks: blocks) }
            case "tbl": try appendTable(element, to: text, blocks: blocks)
            case "sdt": try append(element.first("sdtContent")?.elements ?? [], to: text, blocks: blocks)
            case "customXml", "ins", "moveTo": try append(element.elements, to: text, blocks: blocks)
            default: break
            }
            try Task.checkCancellation()
        }
    }

    private func appendParagraph(_ element: OfficeElement, next: OfficeElement?, to text: NSMutableAttributedString,
                                 blocks: [NSTextBlock]) throws {
        let own = element.first("pPr")
        let styleID = own?.first("pStyle")?.value() ?? defaultStyle
        let chain = chain(styleID)
        let sources = [defaults.paragraph] + chain.map(\.paragraph)
        // Die Nummerierung kann aus der Vorlage kommen; Nummer 0 schaltet sie ab.
        var numbering: String?, level = 0
        for source in sources + [own] {
            guard let properties = source?.first("numPr") else { continue }
            if let id = properties.first("numId")?.value() { numbering = id == "0" ? nil : id }
            if let index = properties.first("ilvl")?.number() { level = Int(index) }
        }

        var layout = ParagraphLayout()
        for source in sources { layout.apply(source) }
        let definition = numbering.flatMap { numberings[$0] }
        layout.apply(definition.flatMap { levels[$0.definition]?[level]?.paragraph })
        layout.apply(own)
        // „Kein Abstand zwischen Absätzen gleicher Formatierung“, üblich bei Listen.
        if layout.isContextual, let next, (next.first("pPr")?.first("pStyle")?.value() ?? defaultStyle) == styleID {
            layout.after = 0
        }

        var run = RunFormat(themeFonts: themeFonts)
        for source in [defaults.run] + chain.map(\.run) { run.apply(source) }

        let style = layout.style(blocks: blocks)
        if style.headerLevel == 0, chain.last?.name == "title" { style.headerLevel = 1 }
        let start = text.length
        if layout.breaksPage, text.length > 0 { text.append(NSAttributedString(string: "\u{0C}")) }
        if let numbering, let definition, let marker = nextMarker(numbering, definition.definition, definition.starts, level) {
            if style.headerLevel > 0 {
                text.append(NSAttributedString(string: marker + " ", attributes: run.attributes))
            } else {
                ListMarkers.setIndent(style, marker: layout.left + layout.first, text: layout.left)
                style.textLists = lists[definition.definition].map { lists in lists.keys.sorted().compactMap { lists[$0] } } ?? []
                text.append(NSAttributedString(string: "\t\(marker)\t", attributes: run.attributes))
            }
        }
        try appendInline(element.elements, format: run, link: nil, to: text)
        text.append(NSAttributedString(string: "\n", attributes: run.attributes))
        let whole = NSRange(location: start, length: text.length - start)
        if style.textLists.isEmpty, let depth = Self.level(of: "list continue", in: chain) {
            style.textLists = Array(openLists.prefix(depth))
        }
        openLists = style.textLists
        text.addAttribute(.paragraphStyle, value: style, range: whole)
        if let depth = Self.level(of: "quote", in: chain) ?? Self.level(of: "intense quote", in: chain) {
            text.addAttribute(.quoteLevel, value: depth, range: whole)
        }
        if whole.length == 1, let border = own?.first("pBdr")?.elements.first(where: { ["top", "bottom"].contains($0.localName) }),
           border.isOn, border.value() != "nil" {
            text.addAttribute(.isRule, value: true, range: whole)
        }

        // Farbige Flächen hinter Textfeldern und Absätzen fehlen hier; weißer Text wäre darauf unsichtbar.
        guard !blocks.contains(where: { $0.backgroundColor != nil }) else { return }
        text.enumerateAttributes(in: NSRange(location: start, length: text.length - start)) { attributes, range, _ in
            guard let color = attributes[.foregroundColor] as? NSColor, attributes[.backgroundColor] == nil,
                  min(color.redComponent, color.greenComponent, color.blueComponent) > 0.9 else { return }
            text.removeAttribute(.foregroundColor, range: range)
        }
    }

    /// 1 für „Quote“, 2 für „Quote 2“ und so weiter; `nil`, wenn der Absatz eine andere Vorlage hat.
    private static func level(of name: String, in chain: [Style]) -> Int? {
        for style in chain.reversed() where style.name.hasPrefix(name) {
            let rest = style.name.dropFirst(name.count).trimmingCharacters(in: .whitespaces)
            if rest.isEmpty { return 1 }
            if let level = Int(rest) { return min(max(level, 1), 9) }
        }
        return nil
    }

    /// Zählt weiter und gibt das Zeichen zurück; `nil` bei Ebenen ohne sichtbares Zeichen.
    private func nextMarker(_ numbering: String, _ definition: String, _ starts: [Int: Int], _ level: Int) -> String? {
        guard let info = levels[definition]?[level] else { return nil }
        if usedNumberings.insert(numbering).inserted {
            for (level, start) in starts { counters[definition, default: [:]][level] = start - 1 }
            if !starts.isEmpty { lists[definition] = nil }
        }
        let isNew = lists[definition]?[level] == nil
        let number = counters[definition]?[level].map { $0 + 1 } ?? info.start
        counters[definition, default: [:]][level] = number
        for deeper in counters[definition]!.keys where deeper > level { counters[definition]![deeper] = nil }
        lists[definition] = (lists[definition] ?? [:]).filter { $0.key <= level }
        for index in 0...level where lists[definition]![index] == nil {
            let format = levels[definition]?[index]?.format ?? "bullet"
            let list = NSTextList(markerFormat: Self.markerFormat(format, level: index), options: 0)
            if index == level, isNew { list.startingItemNumber = number }
            lists[definition]![index] = list
        }

        if info.format == "none" { return nil }
        if info.format == "bullet" { return Self.bullet(info.text, level: level) }
        var text = info.text
        for index in 0...8 where text.contains("%\(index + 1)") {
            let format = levels[definition]?[index]?.format ?? "decimal"
            let value = counters[definition]?[index] ?? levels[definition]?[index]?.start ?? 1
            text = text.replacingOccurrences(of: "%\(index + 1)", with: Self.number(value, format))
        }
        return text.isEmpty ? nil : text
    }

    private static func markerFormat(_ format: String, level: Int) -> NSTextList.MarkerFormat {
        switch format {
        case "bullet", "none": [.disc, .circle, .square][level % 3]
        case "lowerLetter": .lowercaseAlpha
        case "upperLetter": .uppercaseAlpha
        case "lowerRoman": .lowercaseRoman
        case "upperRoman": .uppercaseRoman
        default: .decimal
        }
    }

    private static func number(_ value: Int, _ format: String) -> String {
        if format == "decimalZero" { return String(format: "%02d", value) }
        return NSTextList(markerFormat: markerFormat(format, level: 0), options: 0).marker(forItemNumber: max(value, 0))
    }

    /// Word speichert Aufzählungszeichen als Zeichen der Schriften Symbol und Wingdings, die sonst nichts bedeuten.
    private static func bullet(_ text: String, level: Int) -> String {
        guard let scalar = text.unicodeScalars.first else { return "•" }
        if text == "o" { return "◦" }
        if scalar.value == 0xF0A7 { return "▪" }
        return (0xE000...0xF8FF).contains(scalar.value) ? "•" : text
    }

    // MARK: Tabellen

    private func appendTable(_ element: OfficeElement, to text: NSMutableAttributedString, blocks: [NSTextBlock]) throws {
        struct Place { let cell: OfficeElement; let column: Int; let span: Int; let merge: String? }
        func unwrapped(_ parent: OfficeElement, _ name: String) -> [OfficeElement] {
            parent.elements.flatMap { child -> [OfficeElement] in
                if child.localName == name { return [child] }
                if child.localName == "sdt" { return child.first("sdtContent").map { unwrapped($0, name) } ?? [] }
                return ["ins", "customXml"].contains(child.localName) ? unwrapped(child, name) : []
            }
        }
        let rows = unwrapped(element, "tr").map { row -> [Place] in
            var column = Int(row.first("trPr")?.first("gridBefore")?.number() ?? 0)
            return unwrapped(row, "tc").map { cell in
                let properties = cell.first("tcPr")
                let span = min(max(Int(properties?.first("gridSpan")?.number() ?? 1), 1), 100)
                defer { column += span }
                return Place(cell: cell, column: column, span: span,
                             merge: properties?.first("vMerge").map { $0.value() ?? "continue" })
            }
        }
        let columnCount = rows.joined().map { $0.column + $0.span }.max() ?? 0
        guard columnCount > 0 else { return }

        var widths = element.first("tblGrid")?.all("gridCol").map { ($0.number("w") ?? 0) / 20 } ?? []
        if widths.count < columnCount || widths.contains(where: { $0 <= 0 }) {
            widths = Array(repeating: contentWidth / CGFloat(columnCount), count: columnCount)
        }
        let total = widths.reduce(0, +)
        let scale = blocks.isEmpty ? min(1, contentWidth / total) : 1

        let properties = element.first("tblPr")
        let borders = properties?.first("tblBorders")
            ?? chain(properties?.first("tblStyle")?.value()).last { $0.table?.first("tblBorders") != nil }?.table?.first("tblBorders")
        let hasBorder = borders?.elements.contains { $0.isOn && $0.value() != "nil" } ?? false

        let table = NSTextTable()
        table.numberOfColumns = columnCount
        table.collapsesBorders = true
        for (row, places) in rows.enumerated() {
            for place in places where place.merge != "continue" {
                var height = 1
                if place.merge == "restart" {
                    while row + height < rows.count,
                          rows[row + height].contains(where: { $0.column == place.column && $0.merge == "continue" }) { height += 1 }
                }
                let block = NSTextTableBlock(table: table, startingRow: row, rowSpan: height,
                                             startingColumn: place.column, columnSpan: place.span)
                let width = widths[place.column..<(place.column + place.span)].reduce(0, +) * scale
                block.setContentWidth(max(width - 10, 4), type: .absoluteValueType)
                block.setWidth(4, type: .absoluteValueType, for: .padding)
                let own = place.cell.first("tcPr")?.first("tcBorders")?.elements.contains { $0.isOn && $0.value() != "nil" }
                if own ?? hasBorder {
                    block.setWidth(0.5, type: .absoluteValueType, for: .border)
                    block.setBorderColor(.black)
                }
                if let fill = place.cell.first("tcPr")?.first("shd")?.value("fill") {
                    block.backgroundColor = RunStyle.color(hex: fill)
                }
                let start = text.length
                try append(place.cell.elements, to: text, blocks: blocks + [block])
                // Eine Zelle ohne Absatz würde sonst fehlen.
                if text.length == start {
                    text.append(NSAttributedString(string: "\n", attributes: [
                        .paragraphStyle: ParagraphLayout().style(blocks: blocks + [block])]))
                }
            }
        }
    }

    // MARK: Text

    private func appendInline(_ elements: [OfficeElement], format: RunFormat, link: String?,
                              to text: NSMutableAttributedString) throws {
        for element in elements {
            switch element.localName {
            case "r":
                var format = format
                let properties = element.first("rPr")
                for style in chain(properties?.first("rStyle")?.value()) { format.apply(style.run) }
                format.apply(properties)
                try appendRun(element, format: format, link: link, to: text)
            case "hyperlink":
                let target = element.value("id").flatMap { relations[$0] }
                let anchor = element.value("anchor").map { "#" + $0 }
                try appendInline(element.elements, format: format, link: target.map { $0 + (anchor ?? "") } ?? link, to: text)
            case "fldSimple":
                fields.append(Field(instruction: element.value("instr") ?? "", showsResult: true))
                try appendInline(element.elements, format: format, link: link, to: text)
                fields.removeLast()
            case "AlternateContent":
                try appendInline((element.first("Choice") ?? element.first("Fallback"))?.elements ?? [],
                                 format: format, link: link, to: text)
            case "pPr", "rPr", "del", "moveFrom": break
            // Etwa Einfügungen aus der Änderungsverfolgung, Inhaltssteuerelemente und Formeln.
            default: try appendInline(element.elements, format: format, link: link, to: text)
            }
        }
    }

    private func appendRun(_ run: OfficeElement, format: RunFormat, link: String?, to text: NSMutableAttributedString) throws {
        for element in run.elements {
            switch element.localName {
            case "fldChar":
                switch element.value("fldCharType") {
                case "begin": fields.append(Field())
                case "separate": if !fields.isEmpty { fields[fields.count - 1].showsResult = true }
                default: _ = fields.popLast()
                }
                continue
            case "instrText":
                if !fields.isEmpty { fields[fields.count - 1].instruction += element.text }
                continue
            default: break
            }
            guard fields.allSatisfy(\.showsResult), !format.isHidden else { continue }

            var attributes = format.attributes
            if let link = link ?? fields.lazy.compactMap({ Self.address(in: $0.instruction) }).last { attributes[.link] = link }
            if let field = fields.last?.instruction.split(separator: " ").first, ["PAGE", "NUMPAGES"].contains(field) {
                attributes[.pageField] = String(field)
            }
            func add(_ string: String) { text.append(NSAttributedString(string: string, attributes: attributes)) }

            switch element.localName {
            case "t": add(format.isUppercase ? element.text.uppercased() : element.text)
            case "tab", "ptab": add("\t")
            case "br": add(element.value("type") == "page" ? "\u{0C}" : "\u{2028}")
            case "cr": add("\u{2028}")
            case "noBreakHyphen": add("\u{2011}")
            case "softHyphen": add("\u{AD}")
            case "sym":
                guard let code = element.value("char").flatMap({ UInt32($0, radix: 16) }), let scalar = Unicode.Scalar(code)
                else { break }
                if let font = element.value("font").flatMap({ NSFont(name: $0, size: format.size) }) { attributes[.font] = font }
                add(String(scalar))
            case "footnoteReference", "endnoteReference":
                guard let id = element.value("id") else { break }
                notes.append((element.localName == "footnoteReference" ? "footnotes" : "endnotes", id))
                if attributes[.superscript] == nil { RunStyle.raise(&attributes) }
                add("\(notes.count)")
            case "drawing", "pict", "object": try appendDrawing(element, attributes, to: text)
            case "AlternateContent":
                let choice = element.first("Choice") ?? element.first("Fallback")
                for drawing in choice?.elements ?? [] { try appendDrawing(drawing, attributes, to: text) }
            default: break
            }
        }
    }

    /// Die Adresse aus `HYPERLINK "https://…"`. Verweise innerhalb des Dokuments (`\l`) haben keine.
    private static func address(in instruction: String) -> String? {
        let parts = instruction.trimmingCharacters(in: .whitespaces).components(separatedBy: "\"")
        guard parts.count >= 3, parts[0].trimmingCharacters(in: .whitespaces) == "HYPERLINK" else { return nil }
        return parts[1]
    }

    private func appendDrawing(_ element: OfficeElement, _ attributes: [NSAttributedString.Key: Any],
                               to text: NSMutableAttributedString) throws {
        if let box = element.descendant("txbxContent") {
            pendingBoxes.append(box)
            return
        }
        let reference = element.descendant("blip")?.value("embed") ?? element.descendant("imagedata")?.value("id")
        guard let path = reference.flatMap({ relations[$0] }), let data = try archive.file(path) else { return }
        var size: CGSize?
        if let extent = element.descendant("extent"), let width = extent.number("cx"), let height = extent.number("cy"),
           width > 0, height > 0 {
            size = CGSize(width: width / 12700, height: height / 12700)
        }
        guard let attachment = EmbeddedImage.attachment(data, size: size) else { return }
        let image = NSMutableAttributedString(attachment: attachment)
        image.addAttributes(attributes, range: NSRange(location: 0, length: image.length))
        text.append(image)
    }

    /// Fuß- und Endnoten gesammelt am Schluss.
    private func appendNotes(to text: NSMutableAttributedString) throws {
        guard !notes.isEmpty else { return }
        text.append(NSAttributedString(string: "\n"))
        var parts: [String: [String: OfficeElement]] = [:]
        var index = 0
        // Notizen können selbst auf weitere verweisen, deshalb wächst die Liste unterwegs.
        while index < notes.count {
            let note = notes[index]
            index += 1
            if parts[note.kind] == nil {
                let all = try part(note.kind)?.elements ?? []
                parts[note.kind] = Dictionary(all.compactMap { item in item.value("id").map { ($0, item) } }) { first, _ in first }
            }
            guard let content = parts[note.kind]?[note.id] else { continue }
            let start = text.length
            try append(content.elements, to: text, blocks: [])
            guard text.length > start else { continue }
            var attributes = text.attributes(at: start, effectiveRange: nil)
            if attributes[.superscript] == nil { RunStyle.raise(&attributes) }
            text.insert(NSAttributedString(string: "\(index) ", attributes: attributes), at: start)
        }
    }
}

/// Absatzformat, aus Vorlagen und eigenen Angaben zusammengesetzt. Maße in Punkt.
private struct ParagraphLayout {
    var alignment = NSTextAlignment.natural
    var left: CGFloat = 0, right: CGFloat = 0
    /// Erste Zeile relativ zu `left`; negativ bei hängendem Einzug.
    var first: CGFloat = 0
    var before: CGFloat = 0, after: CGFloat = 0
    var lineMultiple: CGFloat = 0, exactLine: CGFloat = 0, minimumLine: CGFloat = 0
    var outline: Int?
    var breaksPage = false, isContextual = false
    var tabs: [NSTextTab] = []

    mutating func apply(_ properties: OfficeElement?) {
        for element in properties?.elements ?? [] {
            switch element.localName {
            case "jc":
                switch element.value() {
                case "center": alignment = .center
                case "right", "end": alignment = .right
                case "both", "distribute": alignment = .justified
                default: alignment = .left
                }
            case "ind":
                if let value = element.number("left") ?? element.number("start") { left = value / 20 }
                if let value = element.number("right") ?? element.number("end") { right = value / 20 }
                if let value = element.number("firstLine") { first = value / 20 }
                if let value = element.number("hanging") { first = -value / 20 }
            case "spacing":
                if let value = element.number("before") { before = value / 20 }
                if let value = element.number("after") { after = value / 20 }
                guard let line = element.number("line"), line > 0 else { break }
                (lineMultiple, exactLine, minimumLine) = (0, 0, 0)
                switch element.value("lineRule") {
                case "exact": exactLine = line / 20
                case "atLeast": minimumLine = line / 20
                default: lineMultiple = line / 240
                }
            case "outlineLvl": outline = element.number().map { Int($0) }
            case "pageBreakBefore": breaksPage = element.isOn
            case "contextualSpacing": isContextual = element.isOn
            case "tabs":
                for tab in element.all("tab") {
                    guard let position = tab.number("pos") else { continue }
                    tabs.removeAll { abs($0.location - position / 20) < 0.1 }
                    let kinds: [String: NSTextAlignment] = ["center": .center, "right": .right, "end": .right, "decimal": .right]
                    if tab.value() != "clear" {
                        tabs.append(NSTextTab(textAlignment: kinds[tab.value() ?? ""] ?? .left, location: position / 20))
                    }
                }
            default: break
            }
        }
    }

    func style(blocks: [NSTextBlock]) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.headIndent = max(left, 0)
        style.firstLineHeadIndent = max(left + first, 0)
        style.tailIndent = right > 0 ? -right : 0
        style.paragraphSpacingBefore = before
        style.paragraphSpacing = after
        style.lineHeightMultiple = lineMultiple == 1 ? 0 : lineMultiple
        style.minimumLineHeight = max(exactLine, minimumLine)
        style.maximumLineHeight = exactLine
        style.headerLevel = outline.map { $0 < 9 ? min($0 + 1, 6) : 0 } ?? 0
        style.defaultTabInterval = 35.4
        style.tabStops = tabs.sorted { $0.location < $1.location }
        style.textBlocks = blocks
        return style
    }
}

/// Zeichenformat, aus Vorlagen und eigenen Angaben zusammengesetzt.
private struct RunFormat {
    let themeFonts: [String: String]
    /// Vorgaben von Word, wenn die Datei nichts sagt.
    var font = "Times New Roman", size: CGFloat = 10
    var isBold = false, isItalic = false, isUnderlined = false, isStruck = false
    var isHidden = false, isUppercase = false
    var color: String?, background: String?
    var baseline = 0

    init(themeFonts: [String: String]) { self.themeFonts = themeFonts }

    mutating func apply(_ properties: OfficeElement?) {
        for element in properties?.elements ?? [] {
            switch element.localName {
            case "rFonts":
                if let name = element.value("ascii") ?? element.value("hAnsi") { font = name }
                if let theme = element.value("asciiTheme"),
                   let name = themeFonts[theme.hasPrefix("major") ? "major" : "minor"], !name.isEmpty { font = name }
            case "sz": if let value = element.number(), value > 0 { size = value / 2 }
            case "b": isBold = element.isOn
            case "i": isItalic = element.isOn
            case "u": isUnderlined = element.isOn
            case "strike", "dstrike": isStruck = element.isOn
            case "vanish": isHidden = element.isOn
            case "caps": isUppercase = element.isOn
            case "color": color = element.value() == "auto" ? nil : element.value()
            case "highlight": background = Self.highlights[element.value() ?? ""]
            case "shd": background = element.value("fill").flatMap { $0 == "auto" ? nil : $0 }
            case "vertAlign": baseline = element.value() == "superscript" ? 1 : element.value() == "subscript" ? -1 : 0
            default: break
            }
        }
    }

    private static let highlights = [
        "yellow": "FFFF00", "green": "00FF00", "cyan": "00FFFF", "magenta": "FF00FF", "blue": "0000FF", "red": "FF0000",
        "darkBlue": "000080", "darkCyan": "008080", "darkGreen": "008000", "darkMagenta": "800080", "darkRed": "800000",
        "darkYellow": "808000", "darkGray": "808080", "lightGray": "C0C0C0", "black": "000000", "white": "FFFFFF",
    ]

    var attributes: [NSAttributedString.Key: Any] {
        var result: [NSAttributedString.Key: Any] = [.font: DocumentFont.font(font, size: size, bold: isBold, italic: isItalic)]
        if isUnderlined { result[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if isStruck { result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let color = color.flatMap(RunStyle.color) { result[.foregroundColor] = color }
        if let color = background.flatMap(RunStyle.color) { result[.backgroundColor] = color }
        if baseline != 0 {
            result[.superscript] = baseline
            result[.font] = DocumentFont.font(font, size: size * RunStyle.scriptScale, bold: isBold, italic: isItalic)
        }
        return result
    }
}

enum DocumentFont {
    /// Microsofts Schriften fehlen auf vielen Macs; dann eine, die ähnlich wirkt.
    static func font(_ name: String, size: CGFloat, bold: Bool, italic: Bool) -> NSFont {
        let manager = NSFontManager.shared
        var traits: NSFontTraitMask = []
        if bold { traits.insert(.boldFontMask) }
        if italic { traits.insert(.italicFontMask) }
        for family in [name, substitute(name)] {
            if let font = manager.font(withFamily: family, traits: traits, weight: bold ? 9 : 5, size: size)
                ?? NSFont(name: family, size: size).map({ manager.convert($0, toHaveTrait: traits) }) { return font }
        }
        return manager.convert(NSFont.systemFont(ofSize: size), toHaveTrait: traits)
    }

    private static func substitute(_ name: String) -> String {
        let lower = name.lowercased()
        if ["mono", "consolas", "courier", "code"].contains(where: lower.contains) { return "Menlo" }
        if ["cambria", "times", "garamond", "georgia", "book", "roman", "serif", "constantia", "palatino"]
            .contains(where: lower.contains), !lower.contains("sans") { return "Times New Roman" }
        return "Helvetica Neue"
    }
}
