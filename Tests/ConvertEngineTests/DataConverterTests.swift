import ConvertEngine
import UniformTypeIdentifiers
import XCTest

final class DataConverterTests: FolderTestCase {
    private func write(_ name: String, _ data: Data) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func result(_ source: URL, _ id: String, _ options: ConversionOptions = .init()) async throws -> Result<URL, Error> {
        let type = try XCTUnwrap(InputType.detect(source))
        let format = try XCTUnwrap(DataConverter().outputs(for: type).first { $0.id == id }, "\(type) → \(id)")
        let runner = ConversionRunner(registry: ConverterRegistry([DataConverter()]), workRoot: workRoot)
        return try await assertUnchanged(source) {
            try await runner.run(ConversionJob(source: source, inputType: type, format: format, options: options))
        }
    }

    private func convert(_ text: String, _ name: String = "daten.csv", to format: OutputFormat,
                         _ options: ConversionOptions = .init()) async throws -> String {
        let source = try write(name, Data(text.utf8))
        let url = try await result(source, format.id, options).get()
        defer { for file in [url, source] { try? FileManager.default.removeItem(at: file) } }
        return try self.text(url)
    }

    private func rows(_ csv: String) async throws -> [[String]] {
        var options = ConversionOptions()
        options.firstRowIsHeader = false
        let json = try await convert(csv, to: .json, options)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String]])
    }

    private func assertFails(_ data: Data, _ name: String, to id: String, _ error: ConversionError,
                             line: UInt = #line) async throws {
        let source = try write(name, data)
        let result = try await result(source, id)
        XCTAssertThrowsError(try result.get(), line: line) { XCTAssertEqual($0 as? ConversionError, error, line: line) }
        XCTAssertEqual(try names(in: folder), [name], line: line)
        XCTAssertEqual(try names(in: workRoot), [], line: line)
        try FileManager.default.removeItem(at: source)
    }

    func testOffers() {
        let ids = { DataConverter().outputs(for: $0).map(\.id) }
        let encodings = ["text.utf8", "text.utf16", "text.windows1252", "text.latin1"]
        XCTAssertEqual(ids(.commaSeparatedText), ["data.json", "doc.md.gfm"] + encodings)
        XCTAssertEqual(ids(.json), ["data.csv", "doc.md.gfm"])
        XCTAssertEqual(ids(.plainText), encodings)
        XCTAssertEqual(ids(.swiftSource), [])
    }

    // MARK: CSV

    /// Akzeptanzkriterium 6: deutsche Excel-Datei.
    func testGermanExcel() async throws {
        let csv = "Name;PLZ;Betrag\r\nMüller & Söhne;01067;1,50 €\r\n\"Weiß; Groß\";80331;2,75 €\r\n"
        let source = try write("excel.csv", try XCTUnwrap(csv.data(using: .windowsCP1252)))
        let json = try await result(source, "data.json").get()
        XCTAssertEqual(try text(json), """
        [
          {
            "Name": "Müller & Söhne",
            "PLZ": "01067",
            "Betrag": "1,50 €"
          },
          {
            "Name": "Weiß; Groß",
            "PLZ": "80331",
            "Betrag": "2,75 €"
          }
        ]

        """)
        let markdown = try await result(source, "doc.md.gfm").get()
        XCTAssertEqual(try text(markdown), """
        | Name | PLZ | Betrag |
        | --- | --- | --- |
        | Müller & Söhne | 01067 | 1,50 € |
        | Weiß; Groß | 80331 | 2,75 € |

        """)
    }

    func testDelimiters() async throws {
        for (csv, expected) in [
            ("a,b\n1,2\n", [["a", "b"], ["1", "2"]]),
            ("a;b\n1,5;2,5\n", [["a", "b"], ["1,5", "2,5"]]),
            ("1,5;2,5\n3,5;4,5\n", [["1,5", "2,5"], ["3,5", "4,5"]]),
            ("a\tb\n1,5\t2;5\n", [["a", "b"], ["1,5", "2;5"]]),
            ("a,b\n\"x;y\",\"p;q;r\"\n", [["a", "b"], ["x;y", "p;q;r"]]),
            ("sep=|\r\na|b\r\n1;2|3;4\r\n", [["a", "b"], ["1;2", "3;4"]]),
            ("nur\neine\n", [["nur"], ["eine"]]),
        ] {
            let found = try await rows(csv)
            XCTAssertEqual(found, expected, csv)
        }
    }

    func testQuotesLineBreaksAndGaps() async throws {
        for (csv, expected) in [
            ("a,b\n\"x, \"\"y\"\"\",\"1\r\n2\"\n", [["a", "b"], ["x, \"y\"", "1\r\n2"]]),
            ("a,b\r1,2", [["a", "b"], ["1", "2"]]),
            ("a,b\n\n1,2\n\n", [["a", "b"], ["1", "2"]]),
            ("a,b,c\n1\n1,2,3\n", [["a", "b", "c"], ["1", "", ""], ["1", "2", "3"]]),
            ("a,b\n3\" Rohr,2\n", [["a", "b"], ["3\" Rohr", "2"]]),
            ("a,b\n,\"\"\n", [["a", "b"], ["", ""]]),
        ] {
            let found = try await rows(csv)
            XCTAssertEqual(found, expected, csv)
        }
    }

    func testEmptyAndDoubleColumnNamesLoseNothing() async throws {
        let json = try await convert("a,a,,a_2\n1,2,3,4\n", to: .json)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: String]])
        XCTAssertEqual(object, [["a": "1", "a_3": "2", "column3": "3", "a_2": "4"]])
        let markdown = try await convert("a,a,\n1,2,3\n", to: .markdown)
        XCTAssertEqual(markdown, "| a | a |  |\n| --- | --- | --- |\n| 1 | 2 | 3 |\n")
    }

    func testBrokenOrEmptyCSVFails() async throws {
        try await assertFails(Data("a,b\n\"offen,2\n".utf8), "a.csv", to: "data.json", .unreadableSource)
        try await assertFails(Data(), "a.csv", to: "data.json", .noTable)
        try await assertFails(Data([0, 1, 2, 0, 255, 0, 0]), "a.csv", to: "data.json", .unreadableSource)
    }

    // MARK: JSON

    func testJSONKeepsColumnOrderAndDigits() async throws {
        let csv = try await convert("""
        [{"z": 12345678901234567890.10, "a": "x, \\"y\\"", "neu": null},
         {"a": "\\u00e4\\ud83d\\ude00\\n", "z": -1e5, "liste": [1, {"b": true}]}]
        """, "daten.json", to: .csv)
        XCTAssertEqual(csv, """
        z,a,neu,liste
        12345678901234567890.10,"x, ""y""\",,
        -1e5,"ä😀
        ",,"[1,{""b"":true}]"

        """)
    }

    func testCSVForExcel() async throws {
        let source = try write("a.json", Data(#"[{"Näme": "a;b", "Zahl": 1.5, "Text": "1.5", "L": [1.5]}]"#.utf8))
        var options = ConversionOptions()
        options.csvForExcel = true
        let url = try await result(source, "data.csv", options).get()
        XCTAssertEqual(try Data(contentsOf: url),
                       Data("\u{FEFF}Näme;Zahl;Text;L\r\n\"a;b\";1,5;1.5;[1.5]\r\n".utf8))
        // Die eigene Datei lässt sich wieder lesen.
        let back = try await result(url, "data.json").get()
        XCTAssertTrue(try text(back).contains("\"Zahl\": \"1,5\""))
        let markdown = try await result(source, "doc.md.gfm", options).get()
        XCTAssertTrue(try text(markdown).contains("| 1.5 |"))
    }

    func testOptionsSurviveMissingAndUnknownValues() throws {
        let stored = Data(#"{"imageQuality": 0.5, "lineEnding": "gibtsnicht", "alt": 1}"#.utf8)
        var expected = ConversionOptions()
        expected.imageQuality = 0.5
        XCTAssertEqual(try JSONDecoder().decode(ConversionOptions.self, from: stored), expected)
        expected.csvForExcel = true
        expected.pageSize = .letter
        XCTAssertEqual(try JSONDecoder().decode(ConversionOptions.self, from: JSONEncoder().encode(expected)), expected)
    }

    func testJSONShapes() async throws {
        for (json, expected) in [
            ("{\"a\": 1, \"b\": false}", "a,b\n1,false\n"),
            ("[[\"a\", \"b\"], [1, 2]]", "a,b\n1,2\n"),
            ("[1, \"zwei\", null]", "value\n1\nzwei\n\"\"\n"),
        ] {
            let csv = try await convert(json, "daten.json", to: .csv)
            XCTAssertEqual(csv, expected)
        }
        for json in ["[]", "3", "[{}]", "[1, {\"a\": 1}]", "[[]]"] {
            try await assertFails(Data(json.utf8), "a.json", to: "data.csv", .noTable)
        }
    }

    /// Streng nach RFC 8259. Foundation duldet nur das Komma am Ende, den Rest lehnt es ebenfalls ab.
    func testJSONSyntax() async throws {
        let deep = String(repeating: "[", count: 100_000)
        for json in ["", "[1,]", "[1", "{\"a\" 1}", "[01]", "[1.]", "[+1]", "[\"a]", "[\"\\x\"]", "[\"\\ud83d\"]", "[tru]",
                     "[1] 2", "['a']", "[\"a\nb\"]", "[-]", "[1e]", deep] {
            try await assertFails(Data(json.utf8), "a.json", to: "data.csv", .unreadableSource)
        }
    }

    func testRoundTrip() async throws {
        let csv = "Name,Text\nä,\"a;b\"\n\"x\n\"\"y\"\"\",\"\t\\\"\n"
        let json = try await convert(csv, to: .json)
        let back = try await convert(json, "daten.json", to: .csv)
        XCTAssertEqual(back, csv)
    }

    // MARK: Markdown

    func testMarkdownEscapes() async throws {
        let markdown = try await convert("a|b,snake_case\n\"1\r\n2\",*x* _y_ <b> `c` [d](e)\n", to: .markdown)
        XCTAssertEqual(markdown, """
        | a\\|b | snake_case |
        | --- | --- |
        | 1<br>2 | \\*x\\* \\_y\\_ \\<b> \\`c\\` \\[d](e) |

        """)
        var options = ConversionOptions()
        options.firstRowIsHeader = false
        let plain = try await convert("1,2\n", to: .markdown, options)
        XCTAssertEqual(plain, "|  |  |\n| --- | --- |\n| 1 | 2 |\n")
    }

    // MARK: Kodierung

    func testReadsEveryEncoding() async throws {
        let text = "Größe: 5 €, „süß“ – très café\n"
        let little = try XCTUnwrap(text.data(using: .utf16LittleEndian)), big = try XCTUnwrap(text.data(using: .utf16BigEndian))
        let sources: [(String, Data)] = [
            ("UTF-8", Data(text.utf8)), ("UTF-8 BOM", Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8)),
            ("UTF-16 LE BOM", Data([0xFF, 0xFE]) + little), ("UTF-16 BE BOM", Data([0xFE, 0xFF]) + big),
            ("UTF-32", try XCTUnwrap(text.data(using: .utf32))),
            ("Windows", try XCTUnwrap(text.data(using: .windowsCP1252))),
            ("Mac", try XCTUnwrap(text.data(using: .macOSRoman))),
        ]
        for (name, data) in sources {
            let url = try await result(try write("notiz.txt", data), "text.utf8").get()
            XCTAssertEqual(try Data(contentsOf: url), Data(text.utf8), name)
            try FileManager.default.removeItem(at: url)
        }
        // Ohne Kennung nur mit überwiegend westlichen Zeichen erkennbar.
        for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian] {
            let url = try await result(try write("notiz.txt", XCTUnwrap("Grüße\n".data(using: encoding))), "text.utf8").get()
            XCTAssertEqual(try self.text(url), "Grüße\n")
            try FileManager.default.removeItem(at: url)
        }
    }

    func testWritesEveryEncodingAsNewFile() async throws {
        // „ü“ zerlegt in u + Punkte, wie es macOS in Dateinamen schreibt.
        let source = try write("notiz.txt", Data("fu\u{308}r 1 §\n".utf8))
        let expected: [(String, Data)] = [
            ("text.utf16", Data([0xFF, 0xFE]) + "fu\u{308}r 1 §\n".data(using: .utf16LittleEndian)!),
            ("text.windows1252", Data([0x66, 0xFC, 0x72, 0x20, 0x31, 0x20, 0xA7, 0x0A])),
            ("text.latin1", Data([0x66, 0xFC, 0x72, 0x20, 0x31, 0x20, 0xA7, 0x0A])),
        ]
        for (index, (id, data)) in expected.enumerated() {
            let url = try await result(source, id).get()
            XCTAssertEqual(url.lastPathComponent, "notiz-\(index + 1).txt")
            XCTAssertEqual(try Data(contentsOf: url), data, id)
        }
    }

    func testUnknownCharacterFails() async throws {
        let euro = Data("ok 5 €".utf8)
        try await assertFails(euro, "a.txt", to: "text.latin1", .notEncodable(character: "€", encoding: "ISO-8859-1"))
        try await assertFails(Data("ok 😀".utf8), "a.txt", to: "text.windows1252",
                              .notEncodable(character: "😀", encoding: "Windows-1252"))
    }

    func testLineEndings() async throws {
        let source = try write("a.txt", Data("1\r\n2\n3\r4\n\n5".utf8))
        for (ending, expected) in [(ConversionOptions.LineEnding.keep, "1\r\n2\n3\r4\n\n5"), (.lf, "1\n2\n3\n4\n\n5"),
                                   (.crlf, "1\r\n2\r\n3\r\n4\r\n\r\n5")] {
            var options = ConversionOptions()
            options.lineEnding = ending
            let url = try await result(source, "text.utf8", options).get()
            XCTAssertEqual(try Data(contentsOf: url), Data(expected.utf8), "\(ending)")
        }
    }

    func testCancelLeavesNothing() async throws {
        let source = try write("a.csv", Data(String(repeating: "a,b\n", count: 200_000).utf8))
        let runner = ConversionRunner(registry: ConverterRegistry([DataConverter()]), workRoot: workRoot)
        let result = try await assertUnchanged(source) {
            let task = Task { try await runner.run(ConversionJob(source: source, inputType: .commaSeparatedText, format: .json)) }
            try await Task.sleep(for: .milliseconds(30))
            task.cancel()
            return try await task.value
        }
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try names(in: folder), ["a.csv"])
        XCTAssertEqual(try names(in: workRoot), [])
    }
}
