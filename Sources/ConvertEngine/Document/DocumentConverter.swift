import Foundation
import UniformTypeIdentifiers

public extension OutputFormat {
    static let pdf = OutputFormat(id: "doc.pdf", category: .document, type: .pdf, fileExtension: "pdf")
    static let docx = OutputFormat(id: "doc.docx", category: .document, type: .docx, fileExtension: "docx")
    static let rtf = OutputFormat(id: "doc.rtf", category: .document, type: .rtf, fileExtension: "rtf")
    static let html = OutputFormat(id: "doc.html", category: .document, type: .html, fileExtension: "html")
    static let txt = OutputFormat(id: "doc.txt", category: .document, type: .plainText, fileExtension: "txt")
}

/// Textdokumente. Bilder, Listen, Tabellen und Links bleiben erhalten, soweit das Zielformat sie kennt.
public struct DocumentConverter: Converter {
    public let supportedInputs: [UTType] = [.docx, .rtf, .html, .odt, .plainText]

    public init() {}

    public func outputs(for input: UTType) -> [OutputFormat] {
        // Genau diese Typen: CSV, Quellcode und andere Untertypen von Text sind keine Dokumente.
        guard supportedInputs.contains(input) else { return [] }
        return [.pdf, .docx, .rtf, .html, .txt].filter { $0.type != input }
    }

    public func convert(job: ConversionJob, progress: @escaping ProgressHandler) async throws -> URL {
        let content = try await DocumentLoader.load(Data(contentsOf: job.source), type: job.inputType)
        progress(0.3)
        return try DocumentOutput.write(content, for: job, progress: progress)
    }
}

/// Schreibt ein Dokument in das gewünschte Format.
enum DocumentOutput {
    static func write(_ content: DocumentContent, for job: ConversionJob, progress: ProgressHandler) throws -> URL {
        try Task.checkCancellation()
        let pageSize = job.options.pageSize, output: Data
        switch job.format {
        case .pdf:
            try PDFRenderer.write(content, pageSize: pageSize, to: job.destination) { progress(0.3 + 0.7 * $0) }
            return job.destination
        case .docx: output = DocxWriter.data(content, pageSize: pageSize)
        case .rtf: output = try RTFWriter.data(content, pageSize: pageSize)
        case .html:
            let title = job.source.deletingPathExtension().lastPathComponent
            output = Data(HTMLWriter.html(content.text, title: title).utf8)
        case .txt: output = Data(PlainTextWriter.text(content.text).utf8)
        default: throw ConversionError.unsupported(input: job.inputType.identifier, format: job.format.id)
        }
        try Task.checkCancellation()
        try output.write(to: job.destination)
        progress(1)
        return job.destination
    }
}
