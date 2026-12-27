import AVFoundation

/// Ton → M4A, WAV oder AIFF; bei Videos die erste eingeschaltete Tonspur.
enum AudioExport {
    /// Gibt die Länge zurück, die das Ergebnis haben muss.
    static func run(_ asset: AVURLAsset, movie: MovieStructure?, job: ConversionJob, progress: @escaping ProgressHandler) async throws -> CMTime {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        var chosen: AVAssetTrack?
        for track in tracks where try await track.load(.isEnabled) { chosen = track; break }
        guard let track = chosen ?? tracks.first else {
            throw movie?.hasAudio == true ? ConversionError.unsupportedAudio : .noAudio
        }
        guard try await track.load(.isDecodable), let source = try await track.load(.formatDescriptions).first,
              let description = CMAudioFormatDescriptionGetStreamBasicDescription(source)?.pointee,
              description.mSampleRate > 0, description.mChannelsPerFrame > 0 else { throw ConversionError.unsupportedAudio }
        let range = try await track.load(.timeRange)

        let settings = Settings(description, layout: layout(of: source), format: job.format, bitrate: job.options.aacBitrate)
        // AIFF führt seine Größe in 32 Bit; WAV weicht über 4 GB auf RF64 aus.
        guard job.format != .aiff || range.duration.seconds * settings.bytesPerSecond < 4_000_000_000 else { throw ConversionError.tooLong }

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings.pcm)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ConversionError.unsupportedAudio }
        reader.add(output)

        let type: AVFileType = switch job.format { case .wav: .wav; case .aiff: .aiff; default: .m4a }
        let writer = try AVAssetWriter(outputURL: job.destination, fileType: type)
        guard writer.canApply(outputSettings: settings.output, forMediaType: .audio) else { throw ConversionError.encodingFailed }
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings.output)
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw ConversionError.encodingFailed }
        writer.add(input)
        if job.format == .m4a { writer.metadata = try await tags(of: asset) }

        guard reader.startReading() else { throw reader.error ?? ConversionError.unreadableSource }
        guard writer.startWriting() else { throw writer.error ?? ConversionError.encodingFailed }
        do {
            writer.startSession(atSourceTime: range.start)
            while let buffer = output.copyNextSampleBuffer() {
                while !input.isReadyForMoreMediaData, writer.status == .writing { try await Task.sleep(for: .milliseconds(2)) }
                try Task.checkCancellation()
                guard input.append(buffer) else { throw writer.error ?? ConversionError.encodingFailed }
                let time = CMSampleBufferGetPresentationTimeStamp(buffer) - range.start
                if time.isNumeric, range.duration.seconds > 0 { progress(min(max(time.seconds / range.duration.seconds, 0), 1)) }
            }
            guard reader.status == .completed else { throw reader.error ?? ConversionError.unreadableSource }
            input.markAsFinished()
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? ConversionError.encodingFailed }
        } catch {
            reader.cancelReading()
            writer.cancelWriting()
            throw error
        }
        return range.duration
    }

    /// Titel, Interpret, Album und Cover, nie Aufnahmeort oder Gerät. Die Kennungen der Quelle (ID3) kennt M4A nicht, deshalb übersetzt.
    private static func tags(of asset: AVAsset) async throws -> [AVMetadataItem] {
        let names: [AVMetadataKey: AVMetadataIdentifier] = [
            .commonKeyTitle: .iTunesMetadataSongName, .commonKeyArtist: .iTunesMetadataArtist,
            .commonKeyAlbumName: .iTunesMetadataAlbum, .commonKeyArtwork: .iTunesMetadataCoverArt,
            .commonKeyCreator: .iTunesMetadataComposer,
        ]
        var result: [AVMetadataItem] = []
        for item in try await asset.load(.commonMetadata) {
            guard let key = item.commonKey, let name = names[key],
                  !result.contains(where: { $0.identifier == name }), let value = try? await item.load(.value) else { continue }
            let new = AVMutableMetadataItem()
            new.identifier = name
            new.value = value
            // Die Textkodierung der Quelle gilt hier nicht; mit ihr gingen Titel mit Umlauten verloren.
            new.dataType = value is String ? kCMMetadataBaseDataType_UTF8 as String : item.dataType
            result.append(new)
        }
        return result
    }

    private static func layout(of format: CMFormatDescription) -> Data? {
        var size = 0
        guard let layout = CMAudioFormatDescriptionGetChannelLayout(format, sizeOut: &size), size > 0 else { return nil }
        return Data(bytes: layout, count: size)
    }
}

private extension AudioExport {
    struct Settings {
        /// Was der Leser liefert, und was am Ende in der Datei steht.
        let pcm: [String: Any], output: [String: Any]
        /// Nur für AIFF von Bedeutung.
        let bytesPerSecond: Double

        init(_ source: AudioStreamBasicDescription, layout: Data?, format: OutputFormat, bitrate: Int) {
            let isAAC = format == .m4a
            let rate = isAAC ? Self.aacRate(source.mSampleRate) : source.mSampleRate
            // M4A höchstens Stereo, das spielt jedes Gerät; WAV und AIFF behalten alle Kanäle.
            let channels = isAAC ? min(Int(source.mChannelsPerFrame), 2) : Int(source.mChannelsPerFrame)
            let bits = isAAC || Self.isHighResolution(source) ? 24 : 16
            var pcm: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: bits, AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: format == .aiff, AVLinearPCMIsNonInterleaved: false,
            ]
            if channels > 2 {
                pcm[AVChannelLayoutKey] = layout ?? {
                    var unknown = AudioChannelLayout()
                    unknown.mChannelLayoutTag = kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels)
                    return Data(bytes: &unknown, count: MemoryLayout<AudioChannelLayout>.size)
                }()
            }
            self.pcm = pcm
            bytesPerSecond = isAAC ? 0 : rate * Double(channels * bits / 8)
            output = isAAC ? [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
                AVEncoderBitRateKey: Self.bitrate(bitrate * 1000, rate: rate, channels: channels),
            ] : pcm
        }

        /// Der Encoder kennt nur diese Raten; dazwischen gilt die nächsthöhere.
        private static func aacRate(_ rate: Double) -> Double {
            [8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000].first { $0 >= rate } ?? 48000
        }

        /// Mehr als 16 Bit nur, wenn die Quelle verlustfrei ist und sie wirklich hat.
        private static func isHighResolution(_ source: AudioStreamBasicDescription) -> Bool {
            switch source.mFormatID {
            case kAudioFormatLinearPCM: source.mBitsPerChannel > 16
            case kAudioFormatAppleLossless, kAudioFormatFLAC: source.mFormatFlags > kAppleLosslessFormatFlag_16BitSourceData
            default: false
            }
        }

        /// Bei niedriger Abtastrate oder Mono sind hohe Bitraten nicht erlaubt; dann die höchste mögliche darunter.
        private static func bitrate(_ wanted: Int, rate: Double, channels: Int) -> Int {
            guard let pcm = AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels)),
                  let aac = AVAudioFormat(settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels]),
                  let allowed = AVAudioConverter(from: pcm, to: aac)?.applicableEncodeBitRates?.map(\.intValue), !allowed.isEmpty
            else { return wanted }
            return allowed.filter { $0 <= wanted }.max() ?? allowed.min() ?? wanted
        }
    }
}
