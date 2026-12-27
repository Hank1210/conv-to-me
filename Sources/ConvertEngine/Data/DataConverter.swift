import Foundation
import UniformTypeIdentifiers

public extension OutputFormat {
    static let json = OutputFormat(id: "data.json", category: .data, type: .json, fileExtension: "json")
    static let csv = OutputFormat(id: "data.csv", category: .data, type: .commaSeparatedText, fileExtension: "csv")
    static let markdown = OutputFormat(id: "doc.md.gfm", category: .document,
                                       type: UTType(importedAs: "net.daringfireball.markdown"), fileExtension: "md")
}

/// Tabellen (CSV, JSON, Markdown) und Textkodierung.
public struct DataConverter: Converter {
    public let supportedInputs: [UTType] = [.commaSeparatedText, .json, .plainText]

    public init() {}

    public func outputs(for input: UTType) -> [OutputFormat] {
        switch input {
        case .commaSeparatedText: [.json, .markdown] + TextEncoding.allCases.map { $0.format(keeping: input, "csv") }
        case .json: [.csv, .markdown]
        case .plainText: TextEncoding.allCases.map { $0.format(keeping: input, "txt") }
        // Untertypen von Text wie Quellcode oder Markdown.
        default: []
        }
    }

    public func convert(job: ConversionJob, progress: @escaping ProgressHandler) async throws -> URL {
        let text = try TextDecoding.string(from: Data(contentsOf: job.source, options: .mappedIfSafe))
        progress(0.2)
        try Task.checkCancellation()

        let output: Data
        if let encoding = TextEncoding.allCases.first(where: { $0.id == job.format.id }) {
            output = try encoding.data(from: LineEndings.converted(text, to: job.options.lineEnding))
        } else {
            let forExcel = job.format == .csv && job.options.csvForExcel
            let table = job.inputType == .json
                ? try Table(json: JSONValue.parse(text), firstRowIsHeader: job.options.firstRowIsHeader,
                            decimalComma: forExcel)
                : try Table(records: CSV.parse(text), firstRowIsHeader: job.options.firstRowIsHeader)
            progress(0.6)
            try Task.checkCancellation()
            switch job.format {
            case .json: output = Data(table.json.utf8)
            case .csv: output = Data((forExcel ? table.excelCSV : table.csv).utf8)
            case .markdown: output = Data(table.markdown.utf8)
            default: throw ConversionError.unsupported(input: job.inputType.identifier, format: job.format.id)
            }
        }
        try Task.checkCancellation()
        try output.write(to: job.destination)
        progress(1)
        return job.destination
    }
}
