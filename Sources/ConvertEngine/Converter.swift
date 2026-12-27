import Foundation
import UniformTypeIdentifiers

/// Fortschritt von 0 bis 1. Kann aus jedem Thread kommen.
public typealias ProgressHandler = @Sendable (Double) -> Void

public enum ConverterKind: Sendable {
    /// Nur Systemframeworks, immer vorhanden.
    case system
    /// Zusätzliches Backend wie ffmpeg oder MarkItDown; wird nur registriert, wenn es vorhanden ist.
    case optional
}

public enum ConversionQuality: Int, Comparable, Sendable {
    case standard, enhanced

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Ein Backend.
public protocol Converter: Sendable {
    var kind: ConverterKind { get }
    /// Untertypen sind eingeschlossen: `.image` umfasst auch `.png`.
    var supportedInputs: [UTType] { get }
    /// Zielformate in der Reihenfolge, in der sie erscheinen sollen. Leer, wenn der Typ doch nicht geht.
    func outputs(for input: UTType) -> [OutputFormat]
    func quality(for input: UTType, to format: OutputFormat) -> ConversionQuality
    /// Schreibt ausschließlich nach `job.destination` und gibt diesen Pfad zurück. `job.source` wird nur gelesen.
    /// Lange Umwandlungen prüfen `Task.checkCancellation()`.
    func convert(job: ConversionJob, progress: @escaping ProgressHandler) async throws -> URL
}

public extension Converter {
    var kind: ConverterKind { .system }
    func quality(for input: UTType, to format: OutputFormat) -> ConversionQuality { .standard }
}

public enum ConversionError: Error, Equatable {
    /// Kein registriertes Backend beherrscht diese Kombination.
    case unsupported(input: String, format: String)
    /// Die Quelle ist beschädigt oder nicht das, was ihr Typ verspricht.
    case unreadableSource
    /// Die Quelle ist mit einem Kennwort verschlüsselt.
    case passwordProtected
    case encodingFailed
    /// Die Quelle ist lesbar, enthält aber keine Zeilen und Spalten.
    case noTable
    /// Die gewählte Textkodierung kennt dieses Zeichen nicht.
    case notEncodable(character: String, encoding: String)
    /// Mit Kopierschutz (DRM) versehen, etwa gekaufte Filme.
    case copyProtected
    case noAudio
    case noVideo
    /// Die Quelle hat Ton, aber in einem Format, das macOS nicht lesen kann.
    case unsupportedAudio
    /// AIFF fasst höchstens 4 GB.
    case tooLong
    /// Das Backend hat keine Datei im Arbeitsordner abgelegt.
    case noOutput
    /// Alle Ausweichnamen sind vergeben.
    case noFreeName
}
