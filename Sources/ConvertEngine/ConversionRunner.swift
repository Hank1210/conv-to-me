import Foundation

/// Führt Aufträge aus. Das Backend arbeitet in einem eigenen Arbeitsordner; erst ein fertiges Ergebnis wird abgelegt.
/// Bei Fehler oder Abbruch entsteht am Ziel deshalb keine Datei.
public struct ConversionRunner: Sendable {
    /// Legt die fertige Datei am gewünschten Pfad ab und gibt den tatsächlichen zurück. Die App setzt hier den
    /// Ordnerzugriff der Sandbox ein.
    public typealias Save = @Sendable (_ file: URL, _ destination: URL) async throws -> URL

    private let registry: ConverterRegistry
    private let workRoot: URL
    private let save: Save

    public init(registry: ConverterRegistry, workRoot: URL = FileManager.default.temporaryDirectory,
                save: @escaping Save = { try OutputWriter.save($0, to: $1) }) {
        self.registry = registry
        self.workRoot = workRoot
        self.save = save
    }

    public func run(_ job: ConversionJob, progress: @escaping ProgressHandler = { _ in }) async throws -> URL {
        guard let converter = registry.converter(for: job.inputType, to: job.format) else {
            throw ConversionError.unsupported(input: job.inputType.identifier, format: job.format.id)
        }
        try Task.checkCancellation()

        let folder = workRoot.appendingPathComponent("ConvertEngine-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let work = folder.appendingPathComponent("output.\(job.format.fileExtension)", isDirectory: false)
        let result = try await converter.convert(job: job.redirected(to: work), progress: progress)
        try Task.checkCancellation()

        // Ein Backend, das etwas anderes als die Arbeitsdatei meldet, hält sich nicht an die Abmachung.
        let isFile = (try? work.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
        guard result.standardizedFileURL == work.standardizedFileURL, isFile else { throw ConversionError.noOutput }
        return try await save(work, job.destination)
    }
}
