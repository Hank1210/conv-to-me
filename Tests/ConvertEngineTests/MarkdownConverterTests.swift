import AppKit
@testable import ConvertEngine
import PDFKit
import UniformTypeIdentifiers
import XCTest

final class MarkdownConverterTests: FolderTestCase {
    private let registry = ConverterRegistry([DocumentConverter(), MarkdownConverter()])

    private func result(_ source: URL, _ format: OutputFormat, _ options: ConversionOptions = .init()) async throws -> Result<URL, Error> {
        let type = try XCTUnwrap(InputType.detect(source))
        let runner = ConversionRunner(registry: registry, workRoot: workRoot)
        return try await assertUnchanged(source) {
            try await runner.run(ConversionJob(source: source, inputType: type, format: format, options: options))
        }
    }

    private func markdown(fromHTML html: String) throws -> String {
        try MarkdownWriter.markdown(MarkupBlock.blocks(of: HTMLTree.parse(html)))
    }

    /// Alles, was die Spezifikation für Markdown nennt.
    private static let sample = """
    # Größe & *Wirkung*

    Ist **fett**, *kursiv*, ***beides***, ~~weg~~, `a | b` und [Link](https://example.org/?a=1&b=2).

    ## Listen

    - [x] erledigt
    - [ ] offen
      1. eins
      2. zwei
         - tief

    3. drei

       Noch ein Absatz.

       ```
       npm install
       ```

    4. vier

    > Zitat **eins**
    >
    > > innen

    ### Code

    ```
    let a = 1

      if a < 2 && b > 1 { }
    ```

    | Name | Preis | Mitte |
    | --- | ---: | :---: |
    | Tee \\| x | 1,50 | **a** |
    | Kaffee | 2 | eins<br>zwei |

    ---

    Ende 5 \\* 3, a_b, H<sub>2</sub>O

    """

    func testOffers() {
        let names = { self.registry.outputs(for: $0).map(\.fileExtension) }
        XCTAssertEqual(names(.markdown), ["pdf", "docx", "rtf", "html", "txt"])
        XCTAssertEqual(names(.docx), ["pdf", "rtf", "html", "txt", "md"])
        XCTAssertEqual(names(.html), ["pdf", "docx", "rtf", "txt", "md"])
        XCTAssertEqual(names(.plainText), ["pdf", "docx", "rtf", "html", "md"])
        XCTAssertEqual(names(.swiftSource), [])
    }

    /// Akzeptanzkriterium 4: Der Umweg über DOCX ändert nichts, nicht einmal die Schreibweise.
    func testRoundTripThroughDocx() async throws {
        let docx = try await result(try makeFile("a.md", Self.sample), .docx).get()
        let back = try await result(docx, .markdown).get()
        XCTAssertEqual(back.lastPathComponent, "a-1.md", "Das Original wurde überschrieben")
        XCTAssertEqual(try text(back), Self.sample)
    }

    func testRoundTripThroughHTML() async throws {
        let html = try await result(try makeFile("a.md", Self.sample), .html).get()
        let back = try await result(html, .markdown).get()
        XCTAssertEqual(try text(back), Self.sample)
    }

    /// Akzeptanzkriterium 5.
    func testHTML() async throws {
        let source = try makeFile("a.md", """
        # Über uns
        ## Über uns

        [hin](#über-uns-1), https://example.org/a_(b). "gerade" -- so

        - [x] fertig

        ```swift
        let a = "<b>"
        ```

        | A | B |
        |---|--:|
        | 1 | |

        <script>alert(1)</script>
        """)
        var options = ConversionOptions()
        let styled = try text(try await result(source, .html, options).get())
        XCTAssertTrue(styled.contains("<style>") && styled.contains("<title>a</title>"))
        XCTAssertTrue(styled.contains("script-src 'none'"))
        options.htmlHasStyle = false
        let html = try text(try await result(source, .html, options).get())
        XCTAssertFalse(html.contains("<style>"))
        for part in ["<h1 id=\"über-uns\">Über uns</h1>", "<h2 id=\"über-uns-1\">",
                     "<a href=\"#über-uns-1\">hin</a>, <a href=\"https://example.org/a_(b)\">https://example.org/a_(b)</a>. &quot;gerade&quot; -- so",
                     "<li class=\"task\"><input type=\"checkbox\" disabled checked> fertig</li>",
                     "<pre><code class=\"language-swift\">let a = &quot;&lt;b&gt;&quot;\n</code></pre>",
                     "<td>1</td><td style=\"text-align: right\"></td>", "&lt;script>alert(1)&lt;/script>"] {
            XCTAssertTrue(html.contains(part), "\(part) fehlt:\n\(html)")
        }
    }

    /// Akzeptanzkriterium 5.
    func testPDF() async throws {
        let url = try await result(try makeFile("a.md", Self.sample), .pdf).get()
        let pdf = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(pdf.pageCount, 1)
        let page = try XCTUnwrap(pdf.page(at: 0)), text = try XCTUnwrap(page.string)
        for part in ["Größe & Wirkung", "☑ erledigt", "4. vier", "if a < 2 && b > 1 { }", "Tee | x"] {
            XCTAssertTrue(text.contains(part), "\(part) fehlt: \(text)")
        }
        XCTAssertEqual(page.annotations.first?.url?.absoluteString, "https://example.org/?a=1&b=2")

        // Hinter dem Code liegt eine graue Fläche, links daneben ist die Seite weiß.
        let line = try XCTUnwrap(pdf.findString("let a = 1").first).bounds(for: page), size = page.bounds(for: .mediaBox).size
        let image = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(page.thumbnail(of: size, for: .mediaBox).tiffRepresentation)))
        let scale = CGFloat(image.pixelsWide) / size.width
        func brightness(x: CGFloat) -> CGFloat {
            image.colorAt(x: Int(x * scale), y: Int((size.height - line.midY) * scale))?.usingColorSpace(.sRGB)?.redComponent ?? -1
        }
        XCTAssertEqual(brightness(x: 400), 0.95, accuracy: 0.02)
        XCTAssertEqual(brightness(x: 30), 1, accuracy: 0.01)
    }

    func testLongCodeBlockKeepsEveryLine() async throws {
        let lines = (0..<300).map { "Zeile\($0)." }
        let url = try await result(try makeFile("a.md", "```\n\(lines.joined(separator: "\n"))\n```\n"), .pdf).get()
        let pdf = try XCTUnwrap(PDFDocument(url: url))
        let text = (0..<pdf.pageCount).map { pdf.page(at: $0)?.string ?? "" }.joined(separator: "\n")
        XCTAssertGreaterThan(pdf.pageCount, 3)
        XCTAssertEqual(lines.filter { !text.contains($0) }, [])
    }

    func testPlainText() async throws {
        let url = try await result(try makeFile("a.md", "# Titel\n\n- a\n- *b*\n\n---\n\n```\nx\n\ny\n```\n"), .txt).get()
        XCTAssertEqual(try text(url), "Titel\n• a\n• b\n---\nx\n\ny\n")
    }

    func testRTF() async throws {
        let rtf = try await result(try makeFile("a.md", Self.sample), .rtf).get()
        let back = try text(try await result(rtf, .markdown).get())
        for part in ["# Größe & *Wirkung*\n", "## Listen\n", "Ist **fett**, *kursiv*", "- [ ] offen\n  1. eins\n  2. zwei\n     - tief",
                     "3. drei\\\n   Noch ein Absatz.", "\n4. vier\n", "| Tee \\| x | 1,50 | **a** |", "if a < 2 && b > 1 { }"] {
            XCTAssertTrue(back.contains(part), "\(part) fehlt:\n\(back)")
        }
    }

    /// Ohne Formatvorlagen entscheidet die Schriftgröße.
    func testHeadingsFromFontSize() async throws {
        let text = NSMutableAttributedString()
        for (line, size) in [("Titel", 24), ("Text, der länger ist als alle Überschriften zusammen.", 12), ("Kapitel", 18), ("Noch ein Text dazu.", 12)] {
            text.append(NSAttributedString(string: line + "\n", attributes: [.font: NSFont(name: "Helvetica", size: CGFloat(size))!]))
        }
        let url = folder.appendingPathComponent("a.rtf")
        try XCTUnwrap(text.rtf(from: NSRange(location: 0, length: text.length))).write(to: url)
        let back = try await result(url, .markdown).get()
        XCTAssertEqual(try self.text(back),
                       "# Titel\n\nText, der länger ist als alle Überschriften zusammen.\n\n## Kapitel\n\nNoch ein Text dazu.\n")
    }

    func testPlainTextStaysAsItIs() async throws {
        let source = folder.appendingPathComponent("a.txt")
        try XCTUnwrap("Größe *\n  # x".data(using: .windowsCP1252)).write(to: source)
        let url = try await result(source, .markdown).get()
        XCTAssertEqual(try text(url), "Größe *\n  # x")
    }

    func testUntidyHTML() throws {
        XCTAssertEqual(try markdown(fromHTML: """
        <title>nein</title><style>p{}</style><main><h2>A <b>B</b></h2>lose<p>eins<p>zwei<br><br>drei &euro;&nbsp;5
        <ul><li>x<ul><li>y</ul><li><p>z</ul><ul><li>neu</ul><script>nein()</script><div hidden>nein</div>
        <pre class="lang-c">\na ``` b\n</pre><dl><dt>W<dd>Sinn</dl><img src="b c.png" alt="Bild [1]"><img src="data:image/png;base64,AAAA">
        <a href="javascript:x()">kein Link</a> <a href="https://example.org">https://example.org</a>
        """), """
        ## A **B**

        lose

        eins

        zwei

        drei €\u{A0}5

        - x
          - y
        - z

        * neu

        ````c
        a ``` b
        ````

        **W**

        Sinn

        ![Bild \\[1\\]](b%20c.png)![Bild]() kein Link <https://example.org>

        """)
    }

    func testTables() throws {
        XCTAssertEqual(try markdown(fromHTML: """
        <table><tr><th>A<th align=right>B<th>C<tr><td colspan=2>breit<td>a|b<tr><td rowspan=2>hoch<td>1<td><ul><li>x<li>y</ul><tr><td>2</table>
        <table><tr><td><h3>Rahmen</h3><table><tr><td>1<td>2<tr><td>3<td>4</table></table>
        """), """
        | A | B | C |
        | --- | ---: | --- |
        | breit |  | a\\|b |
        | hoch | 1 | • x<br>• y |
        |  | 2 |  |

        ### Rahmen

        | 1 | 2 |
        | --- | --- |
        | 3 | 4 |

        """)
    }

    /// Text, der zufällig wie Markdown aussieht, darf keines werden.
    func testEscaping() throws {
        for line in ["# nein", "1. nein", "- nein", "+ nein", "> nein", "---", "===", "* * *", "a * b * c", "_a_ und a_b_c", "[x](y)", "<b>",
                     "&amp;lt;", "`x`", "~~x~~", "\\*", "| a | b |", "![x](y)", "C:\\neu", "2019. war", "http://x_y_z", "-5", "a\u{2028}---", "```"] {
            let html = "<p>\(OfficeXML.escaped(line).replacingOccurrences(of: "\u{2028}", with: "<br>"))</p>"
            let blocks = MarkupBlock.blocks(of: try HTMLTree.parse(MarkdownRenderer.html(try markdown(fromHTML: html), linksAddresses: false)))
            guard blocks.count == 1, case .paragraph(let pieces) = blocks[0] else { XCTFail("\(line): \(blocks)"); continue }
            let text = pieces.map { if case .text(let text, InlineStyle()) = $0 { text } else { "\u{2028}" } }.joined()
            XCTAssertEqual(text, line)
        }
    }

    /// Formate enden oft mitten im Wort oder an Satzzeichen. Dann ist `**` nicht eindeutig.
    func testRandomFormattingSurvives() throws {
        var random = SeededGenerator(state: 42)
        let parts = ["a", "Wort", " ", " b", "c ", ".", ":", "(", ")", "*", "_", "ä", "1", "\"", "`", "<", "[", "]", "\\", "~", "!", "&", "#", "x_y"]
        for _ in 0..<3000 {
            let pieces: [InlinePiece] = (0..<Int.random(in: 1...6, using: &random)).map { _ in
                var style = InlineStyle()
                style.isBold = Int.random(in: 0..<3, using: &random) == 0
                style.isItalic = Int.random(in: 0..<3, using: &random) == 0
                style.isStruck = Int.random(in: 0..<6, using: &random) == 0
                style.isCode = Int.random(in: 0..<8, using: &random) == 0
                if Int.random(in: 0..<6, using: &random) == 0 { style.link = "https://example.org/a?b=1&c" }
                return .text((0..<Int.random(in: 1...3, using: &random)).map { _ in parts.randomElement(using: &random)! }.joined(), style)
            }
            guard !Inline.isBlank(pieces) else { continue }
            let text = InlineMarkdown.text(pieces)
            let blocks = MarkupBlock.blocks(of: try HTMLTree.parse(MarkdownRenderer.html(text, linksAddresses: false)))
            guard blocks.count == 1, case .paragraph(let found) = blocks[0] else { XCTFail("\(text) → \(blocks)"); continue }
            XCTAssertEqual(InlineMarkdown.signature(InlineMarkdown.prepared(found)), InlineMarkdown.signature(InlineMarkdown.prepared(pieces)), text)
        }
    }

    func testDamagedFilesFail() async throws {
        for (name, data) in [("a.docx", Data("kein ZIP".utf8)), ("a.rtf", Data("kein RTF".utf8))] {
            let source = folder.appendingPathComponent(name)
            try data.write(to: source)
            let result = try await result(source, .markdown)
            XCTAssertThrowsError(try result.get()) { XCTAssertEqual($0 as? ConversionError, .unreadableSource) }
            XCTAssertEqual(try names(in: folder), [name])
            XCTAssertEqual(try names(in: workRoot), [])
            try FileManager.default.removeItem(at: source)
        }
    }

    func testCancelLeavesNothing() async throws {
        let source = try makeFile("a.md", String(repeating: "Eine *Zeile* Text\n\n", count: 60_000))
        let runner = ConversionRunner(registry: registry, workRoot: workRoot)
        let result = try await assertUnchanged(source) {
            let task = Task { try await runner.run(ConversionJob(source: source, inputType: .markdown, format: .pdf)) }
            try await Task.sleep(for: .milliseconds(50))
            task.cancel()
            return try await task.value
        }
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try names(in: folder), ["a.md"])
        XCTAssertEqual(try names(in: workRoot), [])
    }
}

/// Immer dieselbe Folge, damit ein Fehler wiederholbar ist.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
