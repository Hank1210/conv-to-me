import Foundation
import UniformTypeIdentifiers

/// Ein Auftrag, unabhängig vom Backend.
public struct ConversionJob: Sendable {
    public let source: URL
    public let inputType: UTType
    public let format: OutputFormat
    public let options: ConversionOptions
    /// Gewünschter Zielpfad. Ist er vergeben, weicht `OutputWriter` auf `name-1` aus. Einem Converter übergibt
    /// `ConversionRunner` hier stattdessen einen Pfad im Arbeitsordner.
    public let destination: URL

    public init(source: URL, inputType: UTType, format: OutputFormat, options: ConversionOptions = .init(),
                destination: URL) {
        self.source = source
        self.inputType = inputType
        self.format = format
        self.options = options
        self.destination = destination
    }

    /// Ziel mit dem Namen der Quelle in `folder`; ohne Angabe neben dem Original.
    public init(source: URL, inputType: UTType, format: OutputFormat, options: ConversionOptions = .init(),
                folder: URL? = nil) {
        let name = OutputNaming.fileName(for: source.lastPathComponent, format: format)
        self.init(source: source, inputType: inputType, format: format, options: options,
                  destination: (folder ?? source.deletingLastPathComponent())
                      .appendingPathComponent(name, isDirectory: false))
    }

    func redirected(to destination: URL) -> ConversionJob {
        ConversionJob(source: source, inputType: inputType, format: format, options: options, destination: destination)
    }
}
