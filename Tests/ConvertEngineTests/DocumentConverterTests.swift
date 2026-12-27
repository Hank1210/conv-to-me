import AppKit
@testable import ConvertEngine
import PDFKit
import UniformTypeIdentifiers
import XCTest

final class DocumentConverterTests: FolderTestCase {
    private func write(_ name: String, _ data: Data) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func result(_ source: URL, _ format: OutputFormat, _ options: ConversionOptions = .init()) async throws -> Result<URL, Error> {
        let type = try XCTUnwrap(InputType.detect(source))
        let runner = ConversionRunner(registry: ConverterRegistry([DocumentConverter()]), workRoot: workRoot)
        return try await assertUnchanged(source) {
            try await runner.run(ConversionJob(source: source, inputType: type, format: format, options: options))
        }
    }

    /// Der Teil zwischen `<body>` und `</body>`.
    private func body(_ url: URL) throws -> String {
        let html = try text(url)
        let start = try XCTUnwrap(html.range(of: "<body>\n")), end = try XCTUnwrap(html.range(of: "</body>"))
        return String(html[start.upperBound..<end.lowerBound])
    }

    private func pdfText(_ url: URL) throws -> String {
        let pdf = try XCTUnwrap(PDFDocument(url: url))
        return (0..<pdf.pageCount).map { pdf.page(at: $0)?.string ?? "" }.joined(separator: "\n")
    }

    // MARK: Erzeugte Testdokumente

    private static func paragraph(_ content: String, _ properties: String = "", run: String = "") -> String {
        "<w:p><w:pPr>\(properties)</w:pPr><w:r><w:rPr>\(run)</w:rPr><w:t xml:space=\"preserve\">\(content)</w:t></w:r></w:p>"
    }

    private static func item(_ text: String, _ level: Int, _ list: Int) -> String {
        paragraph(text, "<w:numPr><w:ilvl w:val=\"\(level)\"/><w:numId w:val=\"\(list)\"/></w:numPr>")
    }

    private static func field(_ instruction: String, _ result: String) -> String {
        "<w:r><w:fldChar w:fldCharType=\"begin\"/></w:r><w:r><w:instrText> \(instruction) </w:instrText></w:r>"
            + "<w:r><w:fldChar w:fldCharType=\"separate\"/></w:r><w:r><w:t>\(result)</w:t></w:r><w:r><w:fldChar w:fldCharType=\"end\"/></w:r>"
    }

    /// Ein DOCX, wie Word es aufbaut: Formate stehen in Vorlagen, nicht am Text.
    private func docx(_ body: String, section: String = "") -> Data {
        let namespaces = "xmlns:w=\"w\" xmlns:r=\"r\" xmlns:a=\"a\" xmlns:wp=\"wp\""
        func level(_ index: Int, _ format: String, _ text: String) -> String {
            "<w:lvl w:ilvl=\"\(index)\"><w:start w:val=\"1\"/><w:numFmt w:val=\"\(format)\"/><w:lvlText w:val=\"\(text)\"/>"
                + "<w:pPr><w:ind w:left=\"\(720 * (index + 1))\" w:hanging=\"360\"/></w:pPr></w:lvl>"
        }
        func relation(_ id: String, _ type: String, _ target: String) -> String {
            "<Relationship Id=\"\(id)\" Type=\"x/\(type)\" Target=\"\(target)\"/>"
        }
        let headings = [(1, 32), (2, 26)].map {
            "<w:style w:type=\"paragraph\" w:styleId=\"H\($0)\"><w:basedOn w:val=\"N\"/><w:pPr><w:outlineLvl w:val=\"\($0 - 1)\"/></w:pPr>"
                + "<w:rPr><w:b/><w:sz w:val=\"\($1)\"/></w:rPr></w:style>"
        }.joined()
        let files: [(String, String)] = [
            ("_rels/.rels", "<Relationships>\(relation("a", "officeDocument", "word/document.xml"))</Relationships>"),
            ("word/_rels/document.xml.rels", "<Relationships>" + relation("s", "styles", "styles.xml")
                + relation("n", "numbering", "numbering.xml") + relation("f", "footnotes", "footnotes.xml")
                + relation("k", "header", "header1.xml") + relation("z", "footer", "footer1.xml")
                + relation("b", "image", "media/bild.png")
                + "<Relationship Id=\"l\" Type=\"x/hyperlink\" Target=\"https://example.org/?a=1&amp;b=2\" TargetMode=\"External\"/></Relationships>"),
            ("word/document.xml", "<w:document \(namespaces)><w:body>\(body)<w:sectPr>\(section)</w:sectPr></w:body></w:document>"),
            ("word/styles.xml", "<w:styles \(namespaces)><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii=\"Helvetica\"/>"
                + "<w:sz w:val=\"22\"/></w:rPr></w:rPrDefault></w:docDefaults><w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"N\"/>\(headings)</w:styles>"),
            ("word/numbering.xml", "<w:numbering \(namespaces)><w:abstractNum w:abstractNumId=\"0\">\(level(0, "bullet", "\u{F0B7}"))\(level(1, "decimal", "%2)"))</w:abstractNum>"
                + "<w:abstractNum w:abstractNumId=\"1\">\(level(0, "decimal", "%1"))\(level(1, "decimal", "%1.%2"))</w:abstractNum>"
                + "<w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num><w:num w:numId=\"2\"><w:abstractNumId w:val=\"1\"/></w:num></w:numbering>"),
            ("word/footnotes.xml", "<w:footnotes \(namespaces)><w:footnote w:id=\"7\">\(Self.paragraph("Quelle"))</w:footnote></w:footnotes>"),
            ("word/header1.xml", "<w:hdr \(namespaces)>\(Self.paragraph("Briefkopf"))</w:hdr>"),
            ("word/footer1.xml", "<w:ftr \(namespaces)><w:p><w:r><w:t xml:space=\"preserve\">Seite </w:t></w:r>\(Self.field("PAGE", "9"))"
                + "<w:r><w:t xml:space=\"preserve\"> von </w:t></w:r>\(Self.field("NUMPAGES", "9"))</w:p></w:ftr>"),
        ]
        let url = folder.appendingPathComponent("tmp.png")
        TestImages.write([TestImages.halves()], as: .png, to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return ZipArchive.archive(files.map { ($0, Data($1.utf8)) } + [("word/media/bild.png", try! Data(contentsOf: url))])
    }

    private static let picture = "<w:p><w:r><w:drawing><wp:inline><wp:extent cx=\"1270000\" cy=\"635000\"/><a:blip r:embed=\"b\"/></wp:inline></w:drawing></w:r></w:p>"

    private static func table(_ rows: String...) -> String {
        "<w:tbl><w:tblPr><w:tblBorders><w:top w:val=\"single\"/></w:tblBorders></w:tblPr><w:tblGrid><w:gridCol w:w=\"2000\"/>"
            + "<w:gridCol w:w=\"2000\"/></w:tblGrid>" + rows.map { "<w:tr>\($0)</w:tr>" }.joined() + "</w:tbl>"
    }

    private static func cell(_ text: String, _ properties: String = "") -> String {
        "<w:tc><w:tcPr>\(properties)</w:tcPr>\(paragraph(text))</w:tc>"
    }

    private static let sample = paragraph("Größe", "<w:pStyle w:val=\"H1\"/>")
        + "<w:p><w:r><w:t>Ist</w:t></w:r><w:r><w:t xml:space=\"preserve\"> </w:t></w:r><w:r><w:rPr><w:b/></w:rPr><w:t>fett</w:t></w:r>"
        + "<w:r><w:t xml:space=\"preserve\"> </w:t></w:r><w:r><w:rPr><w:i/></w:rPr><w:t>kursiv</w:t></w:r><w:r><w:t xml:space=\"preserve\"> </w:t></w:r>"
        + "<w:hyperlink r:id=\"l\"><w:r><w:t>Link</w:t></w:r></w:hyperlink></w:p>"
        + paragraph("Teil", "<w:pStyle w:val=\"H2\"/>")
        + item("A", 0, 1) + item("A1", 1, 1) + item("A2", 1, 1) + item("B", 0, 1) + item("B1", 1, 1)
        + table(cell("breit", "<w:gridSpan w:val=\"2\"/>"),
                cell("hoch", "<w:vMerge w:val=\"restart\"/>") + cell("x"), cell("", "<w:vMerge/>") + cell("y")) + picture

    private static let sampleHTML = """
    <h1>Größe</h1>
    <p>Ist <b>fett</b> <i>kursiv</i> <a href="https://example.org/?a=1&amp;b=2">Link</a></p>
    <h2>Teil</h2>
    <ul>
    <li>A
    <ol>
    <li>A1</li>
    <li>A2</li>
    </ol>
    </li>
    <li>B
    <ol>
    <li>B1</li>
    </ol>
    </li>
    </ul>
    <table class="border">
    <tr><td colspan="2"><p>breit</p></td></tr>
    <tr><td rowspan="2"><p>hoch</p></td><td><p>x</p></td></tr>
    <tr><td><p>y</p></td></tr>
    </table>

    """

    // MARK: Prüfungen

    func testOffers() {
        let ids = { DocumentConverter().outputs(for: $0).map(\.fileExtension) }
        XCTAssertEqual(ids(.docx), ["pdf", "rtf", "html", "txt"])
        XCTAssertEqual(ids(.plainText), ["pdf", "docx", "rtf", "html"])
        XCTAssertEqual(ids(.commaSeparatedText), [])
        XCTAssertEqual(ids(.swiftSource), [])
    }

    func testDocxToHTML() async throws {
        let html = try body(try await result(try write("a.docx", docx(Self.sample)), .html).get())
        XCTAssertTrue(html.hasPrefix(Self.sampleHTML), html)
        XCTAssertTrue(html.contains("<img src=\"data:image/png;base64,"), html)
        XCTAssertTrue(html.contains("width=\"100\" height=\"50\""), html)
    }

    /// Akzeptanzkriterium 3: Überschriften, Fett/Kursiv und Listen bleiben im PDF.
    func testDocxToPDF() async throws {
        let section = "<w:headerReference w:type=\"default\" r:id=\"k\"/><w:footerReference w:type=\"default\" r:id=\"z\"/>"
            + "<w:pgSz w:w=\"16838\" w:h=\"11906\"/>"
        let source = try write("a.docx", docx(Self.sample + "<w:p><w:r><w:br w:type=\"page\"/><w:t>Ende</w:t></w:r></w:p>", section: section))
        let url = try await result(source, .pdf).get()
        let pdf = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(pdf.pageCount, 2)
        let page = try XCTUnwrap(pdf.page(at: 0)), size = page.bounds(for: .mediaBox).size
        XCTAssertGreaterThan(size.width, size.height, "Querformat ging verloren")
        let text = try XCTUnwrap(page.string)
        for part in ["Briefkopf", "Größe", "1) A1", "Seite 1 von 2"] { XCTAssertTrue(text.contains(part), "\(part) fehlt: \(text)") }
        XCTAssertTrue(pdf.page(at: 1)?.string?.contains("Seite 2 von 2") == true)
        XCTAssertEqual(page.annotations.first?.url?.absoluteString, "https://example.org/?a=1&b=2")

        let content = try XCTUnwrap(page.attributedString), string = content.string as NSString
        func font(_ word: String) -> NSFont? {
            content.attribute(.font, at: string.range(of: word).location, effectiveRange: nil) as? NSFont
        }
        XCTAssertEqual(font("Größe")?.pointSize ?? 0, 16, accuracy: 0.5)
        XCTAssertTrue(font("fett")?.fontName.contains("Bold") == true)
        XCTAssertTrue(font("kursiv")?.fontName.contains("Oblique") == true)
    }

    func testPageSize() async throws {
        var options = ConversionOptions()
        for (size, width) in [(ConversionOptions.PageSize.a4, 595.0), (.letter, 612.0)] {
            options.pageSize = size
            let url = try await result(try makeFile("a.txt", "Hallo ä"), .pdf, options).get()
            let page = try XCTUnwrap(PDFDocument(url: url)?.page(at: 0))
            XCTAssertEqual(page.bounds(for: .mediaBox).width, width, accuracy: 1)
            XCTAssertEqual(page.string?.trimmingCharacters(in: .whitespacesAndNewlines), "Hallo ä")
        }
    }

    /// Von HTML nach DOCX und zurück bleibt alles gleich.
    func testRoundTripThroughDocx() async throws {
        let html = try await result(try write("a.docx", docx(Self.sample)), .html).get()
        let written = try await result(html, .docx).get()
        XCTAssertNotEqual(written.lastPathComponent, "a.docx", "Das Original wurde überschrieben")
        let back = try body(try await result(written, .html).get())
        XCTAssertTrue(back.contains("<h1>Größe</h1>"), back)
        XCTAssertTrue(back.contains("<b>fett</b> <i>kursiv</i> <a href=\"https://example.org/?a=1&amp;b=2\">Link</a>"), back)
        XCTAssertTrue(back.contains("<li>A\n<ol>\n<li>A1</li>\n<li>A2</li>\n</ol>\n</li>\n<li>B\n<ol>\n<li>B1</li>"), back)
        XCTAssertTrue(back.contains("rowspan=\"2\""), back)
        XCTAssertTrue(back.contains("colspan=\"2\""), back)
        XCTAssertTrue(back.contains("<img src=\"data:image/png"), back)
    }

    func testDocxDetails() async throws {
        let numbered = { (level: Int) in "<w:pStyle w:val=\"H\(level + 1)\"/><w:numPr><w:ilvl w:val=\"\(level)\"/><w:numId w:val=\"2\"/></w:numPr>" }
        let source = try write("a.docx", docx(
            Self.paragraph("Eins", numbered(0)) + Self.paragraph("Zwei", numbered(1))
                + "<w:p>\(Self.field("HYPERLINK \"https://example.org/f\"", "Feld"))<w:del><w:r><w:delText>weg</w:delText></w:r></w:del>"
                + "<w:ins><w:r><w:t>neu</w:t></w:r></w:ins><w:r><w:rPr><w:vanish/></w:rPr><w:t>geheim</w:t></w:r>"
                + "<w:r><w:footnoteReference w:id=\"7\"/></w:r></w:p>"
                + "<w:p><w:r><w:pict><w:txbxContent>\(Self.paragraph("Kasten", run: "<w:color w:val=\"FFFFFF\"/>"))</w:txbxContent></w:pict></w:r></w:p>"))
        let html = try body(try await result(source, .html).get())
        XCTAssertTrue(html.hasPrefix("<h1>1 Eins</h1>\n<h2>1.1 Zwei</h2>\n<p><a href=\"https://example.org/f\">Feld</a>neu<sup>1</sup></p>\n"), html)
        XCTAssertTrue(html.contains("<p>Kasten</p>"), "Weiß auf Weiß: \(html)")
        XCTAssertTrue(html.contains("<sup>1 </sup>Quelle"), html)
        XCTAssertFalse(html.contains("weg") || html.contains("geheim"), html)
    }

    /// Apples Textsatz schneidet Zeilen ab, die höher als eine Seite sind.
    func testTallTableRowLosesNoText() async throws {
        let words = (0..<3000).map { "W\($0)." }
        let source = try write("a.docx", docx(Self.paragraph("Davor") + Self.table(
            Self.cell(words.joined(separator: " ")) + Self.cell("daneben"), Self.cell("unten") + Self.cell("rechts")) + Self.paragraph("Danach")))
        let found = Set(try pdfText(try await result(source, .pdf).get()).split(whereSeparator: \.isWhitespace).map(String.init))
        XCTAssertEqual((words + ["Davor", "daneben", "unten", "rechts", "Danach"]).filter { !found.contains($0) }, [])
    }

    /// Kurze Tabellenzeilen am Seitenrand ließen die Umwandlung langer Dokumente scheitern.
    func testManySmallTablesAcrossPages() async throws {
        var words: [String] = []
        func word() -> String { words.append("w\(words.count)x"); return words[words.count - 1] }
        var html = "<html><body>"
        for _ in 0..<300 {
            html += "<h2>\(word())</h2><p>\(word())</p><ul><li>\(word())<li>\(word())</ul>"
            html += "<table><tr><th>\(word())<th>\(word())<tr><td>\(word())<td>\(word())</table>"
        }
        let url = try await result(try makeFile("a.html", html + "</body></html>"), .pdf).get()
        let pdf = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertGreaterThan(pdf.pageCount, 30)
        let found = try pdfText(url).split { $0.isWhitespace || $0 == "•" }.map(String.init)
        XCTAssertEqual(found.sorted(), words.sorted())
        for index in 0..<pdf.pageCount {
            let page = try XCTUnwrap(pdf.page(at: index)), length = page.string?.utf16.count ?? 0
            XCTAssertGreaterThan(length, 0, "Seite \(index + 1) ist leer")
            let bounds = try XCTUnwrap(page.selection(for: NSRange(location: 0, length: length))).bounds(for: page)
            XCTAssertGreaterThan(bounds.minY, 50, "Seite \(index + 1) reicht in den Rand")
        }
    }

    /// Den Rest einer Zelle, der unter den Rand reicht, macht der Textsatz ohne Hinweis unsichtbar.
    func testLargeTextInTableAtPageEndLosesNoText() async throws {
        for lines in [4, 9, 14, 19, 24] {
            var words: [String] = []
            func word() -> String { words.append("w\(words.count)x"); return words[words.count - 1] }
            var html = "<html><body>" + (0..<lines).map { _ in "<p>\(word())</p>" }.joined()
            for size in [72, 48, 400] {
                html += "<table><tr><td>\(word())<td style=\"font-size:\(size)pt\">"
                html += (0..<5).map { _ in size == 400 ? "a" : word() }.joined(separator: "<br>") + "<br><span style=\"font-size:12pt\">"
                html += (0..<6).map { _ in word() }.joined(separator: "<br>") + "</span></table>"
            }
            let text = try pdfText(try await result(try makeFile("a\(lines).html", html + "</body></html>"), .pdf).get())
            let found = Set(text.split(whereSeparator: \.isWhitespace).map(String.init))
            XCTAssertEqual(words.filter { !found.contains($0) }, [], "\(lines) Zeilen davor")
        }
    }

    func testHTMLLoadsNothingAndKeepsRelativeLinks() async throws {
        let source = try write("a.html", Data("""
        <p>Grüße <a href="seite/zwei.html#x">weiter</a><img src="http://127.0.0.1:9/a.png" alt="Logo > 1"><img src="b.png"></p>
        <script>document.write("Skript")</script>
        """.utf8))
        let docx = try await result(source, .docx).get()
        let html = try body(try await result(docx, .html).get())
        XCTAssertEqual(html, "<p>Grüße <a href=\"seite/zwei.html#x\">weiter</a>Logo &gt; 1</p>\n")
    }

    func testHTMLEncoding() async throws {
        for (head, encoding) in [("", String.Encoding.utf8), ("", .windowsCP1252), ("<meta charset=iso-8859-1>", .windowsCP1252),
                                 ("<meta http-equiv='Content-Type' content='text/html; charset=koi8-r'>", .init(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.KOI8_R.rawValue))))] {
            let word = head.contains("koi8") ? "Привет" : "Größe"
            let source = try write("a.html", try XCTUnwrap("\(head)<p>\(word)</p>".data(using: encoding)))
            let url = try await result(source, .txt).get()
            XCTAssertEqual(try text(url).trimmingCharacters(in: .newlines), word, head)
            try FileManager.default.removeItem(at: url)
        }
    }

    func testPlainText() async throws {
        let url = try await result(try write("a.docx", docx(Self.sample)), .txt).get()
        XCTAssertEqual(try text(url), "Größe\nIst fett kursiv Link\nTeil\n• A\n  1) A1\n  2) A2\n• B\n  1) B1\nbreit\nhoch\tx\ny\n\n")
    }

    func testRTFKeepsListsAndPictures() async throws {
        let rtf = try await result(try write("a.docx", docx(Self.sample)), .rtf).get()
        XCTAssertTrue(try text(rtf).contains("\\pngblip"))
        let html = try body(try await result(rtf, .html).get())
        XCTAssertTrue(html.contains("<li>A\n<ol>\n<li>A1</li>"), html)
        XCTAssertTrue(html.contains("<b>fett</b> <i>kursiv</i>"), html)
    }

    /// Apples ODT-Leser kennt keine Überschriften; die Ebenen ergänzt `DocumentLoader`.
    func testODTKeepsHeadingsListsAndLinks() async throws {
        let names = ["office", "style", "text", "table"].map { "xmlns:\($0)=\"urn:oasis:names:tc:opendocument:xmlns:\($0):1.0\"" }.joined(separator: " ")
            + " xmlns:fo=\"urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" office:version=\"1.2\""
        let content = "<office:document-content \(names)><office:automatic-styles><style:style style:name=\"T1\" style:family=\"text\">"
            + "<style:text-properties fo:font-weight=\"bold\"/></style:style><text:list-style style:name=\"L1\">"
            + "<text:list-level-style-number text:level=\"1\" style:num-suffix=\".\" style:num-format=\"1\"/></text:list-style></office:automatic-styles>"
            + "<office:body><office:text><text:h text:outline-level=\"2\">Größe</text:h><text:p>Ist <text:span text:style-name=\"T1\">fett</text:span> "
            + "<text:a xlink:type=\"simple\" xlink:href=\"https://example.org/\">Link</text:a></text:p><text:list text:style-name=\"L1\">"
            + "<text:list-item><text:p>eins</text:p></text:list-item><text:list-item><text:p>zwei</text:p></text:list-item></text:list>"
            + "</office:text></office:body></office:document-content>"
        let manifest = { (extra: String) in "<manifest:manifest xmlns:manifest=\"urn:oasis:names:tc:opendocument:xmlns:manifest:1.0\">"
            + "<manifest:file-entry manifest:full-path=\"/\" manifest:media-type=\"application/vnd.oasis.opendocument.text\"/>"
            + "<manifest:file-entry manifest:full-path=\"content.xml\" manifest:media-type=\"text/xml\">\(extra)</manifest:file-entry></manifest:manifest>" }
        let archive = { (extra: String) in ZipArchive.archive([
            ("mimetype", Data("application/vnd.oasis.opendocument.text".utf8)), ("content.xml", Data(content.utf8)),
            ("META-INF/manifest.xml", Data(manifest(extra).utf8)),
        ]) }
        let html = try body(try await result(try write("a.odt", archive("")), .html).get())
        XCTAssertTrue(html.contains("<h2>Größe</h2>"), html)
        XCTAssertTrue(html.contains("<b>fett</b> <a href=\"https://example.org/\">Link</a>"), html)
        XCTAssertTrue(html.contains("<ol>\n<li>eins</li>\n<li>zwei</li>\n</ol>"), html)

        let locked = try await result(try write("b.odt", archive("<manifest:encryption-data/>")), .pdf)
        XCTAssertThrowsError(try locked.get()) { XCTAssertEqual($0 as? ConversionError, .passwordProtected) }
    }

    func testDamagedAndProtectedFilesFail() async throws {
        let whole = docx(Self.sample)
        var changed = whole
        changed[whole.count / 3] ^= 0xFF
        for (name, data, error) in [
            ("a.docx", whole.prefix(whole.count / 2), ConversionError.unreadableSource), ("a.docx", changed, .unreadableSource),
            ("a.docx", Data("kein ZIP".utf8), .unreadableSource), ("a.docx", Data(), .unreadableSource),
            ("a.docx", Data([0xD0, 0xCF, 0x11, 0xE0, 0, 0]), .passwordProtected),
            ("a.odt", Data("kein ZIP".utf8), .unreadableSource), ("a.rtf", Data("kein RTF".utf8), .unreadableSource),
        ] {
            let source = try write(name, Data(data))
            let result = try await result(source, .pdf)
            XCTAssertThrowsError(try result.get(), name) { XCTAssertEqual($0 as? ConversionError, error, name) }
            XCTAssertEqual(try names(in: folder), [name])
            XCTAssertEqual(try names(in: workRoot), [])
            try FileManager.default.removeItem(at: source)
        }
    }

    func testCancelLeavesNothing() async throws {
        let source = try makeFile("a.txt", String(repeating: "Eine Zeile Text\n", count: 100_000))
        let runner = ConversionRunner(registry: ConverterRegistry([DocumentConverter()]), workRoot: workRoot)
        let result = try await assertUnchanged(source) {
            let task = Task { try await runner.run(ConversionJob(source: source, inputType: .plainText, format: .pdf)) }
            try await Task.sleep(for: .milliseconds(100))
            task.cancel()
            return try await task.value
        }
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try names(in: folder), ["a.txt"])
        XCTAssertEqual(try names(in: workRoot), [])
    }
}
