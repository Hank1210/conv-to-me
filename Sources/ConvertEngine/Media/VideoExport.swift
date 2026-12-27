import AVFoundation

/// Video → MP4. Apples Exporter dreht Hochformat richtig, vergrößert nie, rechnet HDR für H.264 um und übernimmt
/// Spuren verlustfrei, wenn sie schon passen.
enum VideoExport {
    /// Gibt die Länge zurück, die das Ergebnis haben muss.
    static func run(_ asset: AVURLAsset, movie: MovieStructure?, job: ConversionJob, progress: @escaping ProgressHandler) async throws -> CMTime {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ConversionError.noVideo }
        guard try await track.load(.isDecodable) else { throw ConversionError.unreadableSource }
        // AVFoundation übergeht Tonformate, die es nicht kennt. Ein stummes Video ohne Hinweis wäre schlimmer als ein Fehler.
        let audio = try await asset.loadTracks(withMediaType: .audio)
        if audio.isEmpty, movie?.hasAudio == true { throw ConversionError.unsupportedAudio }
        for track in audio where try await !track.load(.isDecodable) { throw ConversionError.unsupportedAudio }

        let resolution = job.options.videoResolution, isHEVC = job.format == .hevc
        let preset = switch (isHEVC, resolution) {
        case (false, .original): AVAssetExportPresetHighestQuality
        case (false, .p1080): AVAssetExportPreset1920x1080
        case (false, .p720): AVAssetExportPreset1280x720
        case (true, .p1080), (true, .p720): AVAssetExportPresetHEVC1920x1080
        case (true, .original): AVAssetExportPresetHEVCHighestQuality
        }
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { throw ConversionError.encodingFailed }
        session.outputURL = job.destination
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        // Entfernt Aufnahmeort, Gerät und Titel; das Aufnahmedatum bleibt. Greift nur, solange `metadata` nicht gesetzt ist.
        if job.options.removesVideoMetadata { session.metadataItemFilter = .forSharing() }
        if isHEVC, resolution == .p720, let composition = try await scaled(asset, track, shortSide: 720) {
            session.videoComposition = composition
            // Sonst bekäme 720p mehr Daten als 1080p. Der Exporter richtet die Bitrate danach aus, die Länge bleibt.
            let pixels = Double(composition.renderSize.width * composition.renderSize.height)
            let rate = pixels * Double(max(try await track.load(.nominalFrameRate), 24)) * 0.15 + 256_000
            session.fileLengthLimit = Int64(rate / 8 * (try await asset.load(.duration).seconds))
        }

        try await export(session, progress: progress)
        return try await track.load(.timeRange).duration
    }

    /// Für HEVC in 720p gibt es keine Voreinstellung. `nil`, wenn das Video schon klein genug ist.
    private static func scaled(_ asset: AVAsset, _ track: AVAssetTrack, shortSide: CGFloat) async throws -> AVVideoComposition? {
        let composition = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset)
        let size = composition.renderSize, longSide = shortSide * 16 / 9
        let scale = min(shortSide / min(size.width, size.height), longSide / max(size.width, size.height))
        guard scale < 1 else { return nil }
        // H.265 verlangt gerade Maße.
        composition.renderSize = CGSize(width: (size.width * scale / 2).rounded() * 2, height: (size.height * scale / 2).rounded() * 2)
        let fit = CGAffineTransform(scaleX: composition.renderSize.width / size.width, y: composition.renderSize.height / size.height)
        for case let instruction as AVMutableVideoCompositionInstruction in composition.instructions {
            for case let layer as AVMutableVideoCompositionLayerInstruction in instruction.layerInstructions {
                var start = CGAffineTransform.identity, end = CGAffineTransform.identity, range = CMTimeRange.zero
                let time = instruction.timeRange.start
                _ = layer.getTransformRamp(for: time, start: &start, end: &end, timeRange: &range)
                layer.setTransform(start.concatenating(fit), at: time)
            }
        }
        // Ohne diese Angaben würde aus HDR normales Video.
        if try await track.load(.mediaCharacteristics).contains(.containsHDRVideo) {
            let format = try await track.load(.formatDescriptions).first
            let transfer = format.flatMap { CMFormatDescriptionGetExtension($0, extensionKey: kCMFormatDescriptionExtension_TransferFunction) } as? String
            composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_2020
            composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_2020
            composition.colorTransferFunction = transfer == AVVideoTransferFunction_SMPTE_ST_2084_PQ ? transfer : AVVideoTransferFunction_ITU_R_2100_HLG
        }
        return composition
    }

    /// `cancelExport` und `progress` dürfen aus jedem Thread kommen, die Klasse ist nur nicht so gekennzeichnet.
    private struct Session: @unchecked Sendable { let value: AVAssetExportSession }

    private static func export(_ session: AVAssetExportSession, progress: @escaping ProgressHandler) async throws {
        let shared = Session(value: session)
        let observer = Task {
            while !Task.isCancelled {
                progress(Double(shared.value.progress))
                try await Task.sleep(for: .milliseconds(200))
            }
        }
        defer { observer.cancel() }
        try Task.checkCancellation()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                shared.value.exportAsynchronously { continuation.resume() }
                // Kam der Abbruch vor dem Start, hat er noch nichts bewirkt.
                if Task.isCancelled { shared.value.cancelExport() }
            }
        } onCancel: {
            shared.value.cancelExport()
        }
        try Task.checkCancellation()
        guard session.status == .completed else { throw session.error ?? ConversionError.encodingFailed }
    }
}
