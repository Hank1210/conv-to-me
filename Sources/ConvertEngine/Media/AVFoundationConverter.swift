import AVFoundation
import UniformTypeIdentifiers

public extension OutputFormat {
    static let h264 = OutputFormat(id: "video.mp4.h264", category: .video, type: .mpeg4Movie, fileExtension: "mp4", name: "MP4 (H.264)")
    static let hevc = OutputFormat(id: "video.mp4.hevc", category: .video, type: .mpeg4Movie, fileExtension: "mp4", name: "MP4 (HEVC)")
    static let m4a = OutputFormat(id: "audio.m4a", category: .audio, type: .mpeg4Audio, fileExtension: "m4a")
    static let wav = OutputFormat(id: "audio.wav", category: .audio, type: .wav, fileExtension: "wav")
    static let aiff = OutputFormat(id: "audio.aiff", category: .audio, type: .aiff, fileExtension: "aiff")
}

/// Video und Audio über AVFoundation.
public struct AVFoundationConverter: Converter {
    private static let videoTypes: [UTType] = [.quickTimeMovie, .mpeg4Movie, UTType(importedAs: "com.apple.m4v-video")]
    private static let aifc = UTType(importedAs: "public.aifc-audio")
    private static let audioTypes: [UTType] = [.wav, .aiff, aifc, .mpeg4Audio, UTType(importedAs: "com.apple.m4a-audio"), .mp3,
                                               UTType(importedAs: "com.apple.coreaudio-format")]
    public let supportedInputs = videoTypes + audioTypes

    public init() {}

    /// Bei Ton fehlt wie bei Bildern das Format der Quelle. MP4 bleibt: Dort ändern sich Codec oder Auflösung.
    public func outputs(for input: UTType) -> [OutputFormat] {
        if Self.videoTypes.contains(where: input.conforms) { return [.h264, .hevc, .m4a] }
        return [.m4a, .wav, .aiff].filter { format in
            switch format {
            case .m4a: !input.conforms(to: .mpeg4Audio) && input.identifier != "com.apple.m4a-audio"
            case .aiff: !input.conforms(to: .aiff) && !input.conforms(to: Self.aifc)
            default: !input.conforms(to: format.type)
            }
        }
    }

    public func convert(job: ConversionJob, progress: @escaping ProgressHandler) async throws -> URL {
        let asset = AVURLAsset(url: job.source, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        do {
            // Scheitert schon das Öffnen, liegt es an der Quelle; AVFoundation nennt oft nur einen unbekannten Fehler.
            guard let (isProtected, tracks) = try? await asset.load(.hasProtectedContent, .tracks), !tracks.isEmpty else {
                try Task.checkCancellation()
                throw ConversionError.unreadableSource
            }
            if isProtected { throw ConversionError.copyProtected }
            let movie = MovieStructure(job.source)
            if movie?.isTruncated == true || AudioFile.isTruncated(job.source) { throw ConversionError.unreadableSource }
            let duration: CMTime
            if job.format.category == .video {
                duration = try await VideoExport.run(asset, movie: movie, job: job, progress: progress)
            } else {
                duration = try await AudioExport.run(asset, movie: movie, job: job, progress: progress)
            }
            try Task.checkCancellation()
            try await Self.check(job.destination, format: job.format, duration: duration)
        } catch let error as ConversionError {
            throw error
        } catch {
            try Task.checkCancellation()
            throw Self.translated(error)
        }
        progress(1)
        return job.destination
    }

    /// Bricht die Quelle mittendrin ab, meldet AVFoundation das nicht immer. Ein zu kurzes Ergebnis zählt deshalb als Fehler.
    private static func check(_ url: URL, format: OutputFormat, duration: CMTime) async throws {
        let result = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let length = try await result.load(.duration).seconds, expected = duration.seconds
        let main = try await result.loadTracks(withMediaType: format.category == .video ? .video : .audio)
        guard !main.isEmpty, length.isFinite, length >= expected - max(0.5, expected * 0.01) else {
            throw ConversionError.unreadableSource
        }
    }

    private static func translated(_ error: Error) -> Error {
        guard let error = error as? AVError else { return error }
        switch error.code {
        case .diskFull: return POSIXError(.ENOSPC)
        case .contentIsProtected, .contentIsNotAuthorized: return ConversionError.copyProtected
        case .fileFormatNotRecognized, .fileFailedToParse, .decodeFailed, .decoderNotFound, .invalidSourceMedia, .undecodableMediaData:
            return ConversionError.unreadableSource
        default: return ConversionError.encodingFailed
        }
    }
}
