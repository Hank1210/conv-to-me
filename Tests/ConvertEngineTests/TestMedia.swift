import AVFoundation

/// Erzeugt kleine Videos und Töne. Auch Scripts/test-sandbox.sh benutzt diese Datei, deshalb ohne XCTest.
enum TestMedia {
    struct Failed: Error {}

    /// Bewegtes Muster mit H.264, dazu ein Ton in AAC.
    static func movie(_ url: URL, type: AVFileType = .mov, size: CGSize = CGSize(width: 320, height: 180), seconds: Double = 1,
                      isPortrait: Bool = false, hasVideo: Bool = true, hasAudio: Bool = true,
                      metadata: [AVMetadataItem] = []) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: type)
        writer.metadata = metadata
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height])
        // So wie ein iPhone: quer gespeichert, mit dem Vermerk „um 90° drehen“.
        if isPortrait { video.transform = CGAffineTransform(rotationAngle: .pi / 2).concatenating(.init(translationX: size.height, y: 0)) }
        let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height])
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000])
        if hasVideo { writer.add(video) }
        if hasAudio { writer.add(audio) }
        guard writer.startWriting() else { throw writer.error ?? Failed() }
        writer.startSession(atSourceTime: .zero)

        let frameCount = hasVideo ? Int(seconds * 30) : 0, blockCount = hasAudio ? Int(seconds * 10) : 0
        var frame = 0, block = 0
        while frame < frameCount || block < blockCount {
            guard writer.status == .writing else { throw writer.error ?? Failed() }
            var isWaiting = true
            if frame < frameCount, video.isReadyForMoreMediaData {
                frames.append(try picture(frame, frames.pixelBufferPool), withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
                frame += 1
                isWaiting = false
                if frame == frameCount { video.markAsFinished() }
            }
            if block < blockCount, audio.isReadyForMoreMediaData {
                audio.append(try tone(from: block * 4410, count: 4410))
                block += 1
                isWaiting = false
                if block == blockCount { audio.markAsFinished() }
            }
            if isWaiting { try await Task.sleep(for: .milliseconds(1)) }
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failed() }
    }

    /// Rauschen als unkomprimierter Ton; WAV, AIFF oder CAF je nach Endung.
    static func sound(_ url: URL, seconds: Double = 1, rate: Double = 44100, channels: Int = 2, bits: Int = 16) throws {
        let isAIFF = url.pathExtension == "aiff"
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: bits, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: isAIFF])
        let count = AVAudioFrameCount(seconds * rate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count), let data = buffer.floatChannelData
        else { throw Failed() }
        buffer.frameLength = count
        var random: UInt32 = 1
        for channel in 0..<channels {
            for index in 0..<Int(count) {
                random = random &* 1_664_525 &+ 1_013_904_223
                data[channel][index] = Float(random >> 16) / 65536 - 0.5
            }
        }
        try file.write(from: buffer)
    }

    private static func picture(_ index: Int, _ pool: CVPixelBufferPool?) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &created) == kCVReturnSuccess, let buffer = created,
              CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw Failed() }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw Failed() }
        for row in 0..<CVPixelBufferGetHeight(buffer) {
            memset(base + row * CVPixelBufferGetBytesPerRow(buffer), Int32((row + index * 4) % 256), CVPixelBufferGetBytesPerRow(buffer))
        }
        return buffer
    }

    private static func tone(from start: Int, count: Int) throws -> CMSampleBuffer {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44100, channels: 2, interleaved: true) else { throw Failed() }
        let samples = (0..<count * 2).map { Int16(sin(Double(start + $0 / 2) * 2 * .pi * 440 / 44100) * 8000) }
        var block: CMBlockBuffer?, sample: CMSampleBuffer?
        let bytes = count * 4
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &block) == noErr, let block,
              CMBlockBufferReplaceDataBytes(with: samples, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) == noErr,
              CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: nil, dataBuffer: block, formatDescription: format.formatDescription, sampleCount: count,
                presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: 44100), packetDescriptions: nil,
                sampleBufferOut: &sample) == noErr, let sample else { throw Failed() }
        return sample
    }
}
