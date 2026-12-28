import Foundation
import UniformTypeIdentifiers

public extension OutputFormat {
    static let mp3 = OutputFormat(id: "audio.mp3", category: .audio, type: .mp3, fileExtension: "mp3")
    static let gif = OutputFormat(id: "image.gif", category: .image, type: .gif, fileExtension: "gif")
    static let webm = OutputFormat(id: "video.webm", category: .video, type: .named("webm"), fileExtension: "webm", name: "WebM")
    static let mkv = OutputFormat(id: "video.mkv", category: .video, type: .named("mkv"), fileExtension: "mkv")
}

/// Ein Backend, das ein eigenes Programm im Ordner `Helpers` der App braucht. Fehlt es, wird es nicht registriert.
public protocol HelperConverter: Converter {
    /// Dateiname des Programms.
    static var helperName: String { get }
    init(helper: URL)
}

public extension HelperConverter {
    var kind: ConverterKind { .optional }

    /// `nil`, wenn das Programm in `folder` fehlt.
    init?(in folder: URL) {
        let helper = folder.appendingPathComponent(Self.helperName, isDirectory: false)
        guard FileManager.default.isExecutableFile(atPath: helper.path) else { return nil }
        self.init(helper: helper)
    }
}

/// Platzhalter für Version 2: MKV, WebM und AVI lesen, MP3, GIF, WebM und MKV schreiben. Vorgesehen ist ein LGPL-Build
/// ohne GPL-Teile. Aufgerufen wird das Programm noch nicht.
public struct FFmpegConverter: HelperConverter {
    public static let helperName = "ffmpeg"
    public let helper: URL
    public let supportedInputs = videos + audios

    private static let videos: [UTType] = [.quickTimeMovie, .mpeg4Movie, .named("m4v"), .avi, .named("mkv"), .named("webm")]
    private static let audios: [UTType] = [.wav, .aiff, .mpeg4Audio, .mp3, .named("caf")]

    public init(helper: URL) { self.helper = helper }

    public func outputs(for input: UTType) -> [OutputFormat] {
        let formats: [OutputFormat] = Self.videos.contains(where: input.conforms) ? [.h264, .mp3, .gif, .webm, .mkv] : [.mp3]
        return formats.filter { !input.conforms(to: $0.type) }
    }

    public func convert(job: ConversionJob, progress: @escaping ProgressHandler) async throws -> URL {
        throw ConversionError.unsupported(input: job.inputType.identifier, format: job.format.id)
    }
}

/// Platzhalter für Version 2: PDF, PowerPoint und Excel nach Markdown, mit dem Helfer aus MD to me. Aufgerufen wird das
/// Programm noch nicht.
public struct MarkItDownConverter: HelperConverter {
    public static let helperName = "markitdown"
    public let helper: URL
    public let supportedInputs: [UTType] = [.pdf, .named("pptx"), .named("xlsx")]

    public init(helper: URL) { self.helper = helper }

    public func outputs(for input: UTType) -> [OutputFormat] { [.markdown] }

    public func convert(job: ConversionJob, progress: @escaping ProgressHandler) async throws -> URL {
        throw ConversionError.unsupported(input: job.inputType.identifier, format: job.format.id)
    }
}

/// Was mit Version 2 kommen soll, für den Hinweis in der Oberfläche.
public enum PlannedFormats {
    private static let backends: ConverterRegistry = {
        let none = URL(fileURLWithPath: "/dev/null")
        return ConverterRegistry([FFmpegConverter(helper: none), MarkItDownConverter(helper: none)])
    }()

    /// Geplante Zielformate, die `registry` noch nicht bietet. Leer, sobald ein Backend sie übernimmt.
    public static func outputs(for input: UTType, missingIn registry: ConverterRegistry) -> [OutputFormat] {
        let available = Set(registry.outputs(for: input))
        return backends.outputs(for: input).filter { !available.contains($0) }
    }
}

extension UTType {
    /// Nicht jedes macOS kennt MKV und WebM; dann entsteht ein Ersatztyp, den auch Dateien mit dieser Endung bekommen.
    static func named(_ fileExtension: String) -> UTType { UTType(filenameExtension: fileExtension) ?? .data }
}
