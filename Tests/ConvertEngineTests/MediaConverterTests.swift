import AVFoundation
import ConvertEngine
import UniformTypeIdentifiers
import XCTest

final class MediaConverterTests: FolderTestCase {
    private final class Values: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Double] = []
        func add(_ value: Double) { lock.withLock { values.append(value) } }
        var all: [Double] { lock.withLock { values } }
    }

    private let converter = AVFoundationConverter()

    private func file(_ name: String) -> URL { folder.appendingPathComponent(name) }

    private func movie(_ name: String = "film.mov", size: CGSize = CGSize(width: 320, height: 180), seconds: Double = 1,
                       isPortrait: Bool = false, hasVideo: Bool = true, hasAudio: Bool = true,
                       metadata: [AVMetadataItem] = []) async throws -> URL {
        let url = file(name)
        try await TestMedia.movie(url, type: name.hasSuffix("mp4") ? .mp4 : .mov, size: size, seconds: seconds,
                                  isPortrait: isPortrait, hasVideo: hasVideo, hasAudio: hasAudio, metadata: metadata)
        return url
    }

    private func result(_ source: URL, _ format: OutputFormat, _ options: ConversionOptions = .init(),
                        progress: @escaping ProgressHandler = { _ in }) async throws -> Result<URL, Error> {
        let type = try XCTUnwrap(InputType.detect(source))
        return try await assertUnchanged(source) {
            try await ConversionRunner(registry: ConverterRegistry([self.converter]), workRoot: self.workRoot)
                .run(ConversionJob(source: source, inputType: type, format: format, options: options), progress: progress)
        }
    }

    private func assertFails(_ source: URL, _ format: OutputFormat, _ error: ConversionError, line: UInt = #line) async throws {
        let before = try names(in: folder)
        let result = try await result(source, format)
        XCTAssertThrowsError(try result.get(), line: line) { XCTAssertEqual($0 as? ConversionError, error, line: line) }
        XCTAssertEqual(try names(in: folder), before, line: line)
        XCTAssertEqual(try names(in: workRoot), [], line: line)
    }

    /// Codec, Maße nach dem Drehen, Länge und Zahl der Tonspuren.
    private func describe(_ url: URL) async throws -> (codec: FourCharCode?, size: CGSize, seconds: Double, sounds: Int) {
        let asset = AVURLAsset(url: url), video = try await asset.loadTracks(withMediaType: .video).first
        var size = CGSize.zero, codec: FourCharCode?
        if let video {
            let (natural, transform) = try await video.load(.naturalSize, .preferredTransform)
            size = CGRect(origin: .zero, size: natural).applying(transform).size
            codec = try await video.load(.formatDescriptions).first.map(CMFormatDescriptionGetMediaSubType)
        }
        return (codec, size, try await asset.load(.duration).seconds, try await asset.loadTracks(withMediaType: .audio).count)
    }

    func testOffers() {
        XCTAssertEqual(converter.outputs(for: .quickTimeMovie), [.h264, .hevc, .m4a])
        XCTAssertEqual(converter.outputs(for: .mpeg4Movie), [.h264, .hevc, .m4a])
        XCTAssertEqual(converter.outputs(for: .mp3), [.m4a, .wav, .aiff])
        XCTAssertEqual(converter.outputs(for: .wav), [.m4a, .aiff])
        XCTAssertEqual(converter.outputs(for: .aiff), [.m4a, .wav])
        XCTAssertEqual(converter.outputs(for: UTType(filenameExtension: "m4a")!), [.wav, .aiff])
        XCTAssertEqual(ConverterRegistry([converter]).outputs(for: .avi), [])
    }

    func testVideoCodecsAndProgress() async throws {
        let source = try await movie()
        for (format, codec) in [(OutputFormat.h264, kCMVideoCodecType_H264), (.hevc, kCMVideoCodecType_HEVC)] {
            let values = Values()
            let found = try await describe(try await result(source, format, progress: { values.add($0) }).get())
            XCTAssertEqual(found.codec, codec)
            XCTAssertEqual(found.size, CGSize(width: 320, height: 180), "Kleine Videos werden nicht vergrößert")
            XCTAssertEqual(found.seconds, 1, accuracy: 0.1)
            XCTAssertEqual(found.sounds, 1)
            XCTAssertEqual(values.all, values.all.sorted())
            XCTAssertEqual(values.all.last, 1)
        }
        XCTAssertEqual(try names(in: folder), ["film-1.mp4", "film.mov", "film.mp4"])
    }

    func testResolutionKeepsOrientation() async throws {
        let wide = try await movie("quer.mov", size: CGSize(width: 2560, height: 1440), seconds: 0.5)
        let tall = try await movie("hoch.mov", size: CGSize(width: 2560, height: 1440), seconds: 0.5, isPortrait: true)
        let small = try await movie("klein.mov")
        var options = ConversionOptions()
        for (resolution, long, short) in [(ConversionOptions.VideoResolution.p1080, 1920.0, 1080.0), (.p720, 1280, 720)] {
            options.videoResolution = resolution
            for format in [OutputFormat.h264, .hevc] {
                let sizes = [try await describe(try await result(wide, format, options).get()).size,
                             try await describe(try await result(tall, format, options).get()).size,
                             try await describe(try await result(small, format, options).get()).size]
                XCTAssertEqual(sizes, [CGSize(width: long, height: short), CGSize(width: short, height: long),
                                       CGSize(width: 320, height: 180)], "\(format.name) \(resolution)")
            }
        }
    }

    func testLocationIsRemovedUnlessWanted() async throws {
        func item(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as NSString
            item.dataType = kCMMetadataBaseDataType_UTF8 as String
            return item
        }
        let source = try await movie(metadata: [item(.quickTimeMetadataLocationISO6709, "+52.5200+013.4050/"),
                                                item(.quickTimeMetadataModel, "Testkamera")])
        func hasLocation(_ url: URL) async throws -> Bool {
            let items = try await AVURLAsset(url: url).load(.metadata)
            var texts: [String] = []
            for item in items { if let text = try? await item.load(.stringValue) { texts.append(text) } }
            return texts.contains { $0.contains("52.52") }
        }
        let isInSource = try await hasLocation(source)
        XCTAssertTrue(isInSource)
        for format in [OutputFormat.h264, .hevc, .m4a] {
            let found = try await hasLocation(try await result(source, format).get())
            XCTAssertFalse(found, format.id)
        }
        var options = ConversionOptions()
        options.removesVideoMetadata = false
        let isKept = try await hasLocation(try await result(source, .h264, options).get())
        XCTAssertTrue(isKept)
    }

    func testSoundOfVideo() async throws {
        let found = try await describe(try await result(try await movie(), .m4a).get())
        XCTAssertNil(found.codec)
        XCTAssertEqual(found.sounds, 1)
        XCTAssertEqual(found.seconds, 1, accuracy: 0.1)
        try await assertFails(try await movie("stumm.mov", hasAudio: false), .m4a, .noAudio)
        try await assertFails(try await movie("ton.mp4", hasVideo: false), .h264, .noVideo)
    }

    func testLosslessSoundKeepsEverySample() async throws {
        for (rate, channels, bits) in [(44100.0, 2, 16), (96000, 1, 24), (48000, 6, 16)] {
            let source = file("a\(channels).wav")
            try TestMedia.sound(source, rate: rate, channels: channels, bits: bits)
            let aiff = try await result(source, .aiff).get()
            let back = try await result(aiff, .wav).get()
            let old = try AVAudioFile(forReading: source), new = try AVAudioFile(forReading: back)
            XCTAssertEqual(new.fileFormat.streamDescription.pointee.mBitsPerChannel, UInt32(bits))
            XCTAssertEqual(new.fileFormat.sampleRate, rate)
            XCTAssertEqual(new.fileFormat.channelCount, AVAudioChannelCount(channels))
            XCTAssertEqual(new.length, old.length)
            let buffers = try [old, new].map { file in
                let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
                try file.read(into: buffer)
                return buffer
            }
            for channel in 0..<channels {
                let size = Int(old.length) * MemoryLayout<Float>.size
                XCTAssertEqual(memcmp(buffers[0].floatChannelData![channel], buffers[1].floatChannelData![channel], size), 0, "Kanal \(channel)")
            }
        }
    }

    func testBitrate() async throws {
        let source = file("a.wav")
        try TestMedia.sound(source, seconds: 5)
        var options = ConversionOptions()
        for bitrate in [128, 192, 256] {
            options.aacBitrate = bitrate
            let track = try await AVURLAsset(url: try await result(source, .m4a, options).get()).loadTracks(withMediaType: .audio)[0]
            let found = try await track.load(.estimatedDataRate)
            XCTAssertEqual(Double(found) / 1000, Double(bitrate), accuracy: Double(bitrate) * 0.15)
        }
        // Für 8 kHz Mono sind solche Bitraten verboten; es muss trotzdem gehen.
        let low = file("tief.wav")
        try TestMedia.sound(low, rate: 8000, channels: 1)
        _ = try await result(low, .m4a, options).get()
    }

    func testDamagedFilesFail() async throws {
        let film = try await movie(seconds: 3), sound = file("ton.wav")
        try TestMedia.sound(sound)
        for (source, format) in [(film, OutputFormat.h264), (film, .m4a), (sound, .m4a), (sound, .aiff)] {
            let data = try Data(contentsOf: source), half = file("halb." + source.pathExtension)
            try data.prefix(data.count / 2).write(to: half)
            try await assertFails(half, format, .unreadableSource)
        }
        for name in ["leer.mp4", "leer.wav", "leer.mp3"] {
            try await assertFails(try makeFile(name, ""), .m4a, .unreadableSource)
        }
        try await assertFails(try makeFile("text.mov", "Das ist kein Film."), .h264, .unreadableSource)
    }

    /// AVFoundation übergeht unbekannte Tonspuren; daraus würde unbemerkt ein stummes Video.
    func testUnknownSoundIsNotDroppedSilently() async throws {
        let source = try await movie()
        var data = try Data(contentsOf: source)
        let codec = try XCTUnwrap(data.range(of: Data("mp4a".utf8), options: .backwards))
        data.replaceSubrange(codec, with: Data("xyz9".utf8))
        // Kommt die Kennung öfter vor, stehen alle im Kopf der Datei.
        while let other = data.range(of: Data("mp4a".utf8)) { data.replaceSubrange(other, with: Data("xyz9".utf8)) }
        let changed = file("fremd.mov")
        try data.write(to: changed)
        for format in [OutputFormat.h264, .hevc, .m4a] { try await assertFails(changed, format, .unsupportedAudio) }
    }

    func testCancelLeavesNothing() async throws {
        let film = try await movie(size: CGSize(width: 1920, height: 1080), seconds: 10), sound = file("ton.wav")
        try TestMedia.sound(sound, seconds: 120, rate: 96000)
        for (source, format) in [(film, OutputFormat.hevc), (sound, .m4a)] {
            let before = try names(in: folder), started = expectation(description: "läuft")
            started.assertForOverFulfill = false
            let result = try await assertUnchanged(source) {
                let runner = ConversionRunner(registry: ConverterRegistry([self.converter]), workRoot: self.workRoot)
                let job = ConversionJob(source: source, inputType: try XCTUnwrap(InputType.detect(source)), format: format)
                let task = Task { try await runner.run(job) { if $0 > 0.01 { started.fulfill() } } }
                await self.fulfillment(of: [started], timeout: 20)
                task.cancel()
                return try await task.value
            }
            XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError, "\($0)") }
            XCTAssertEqual(try names(in: folder), before)
            XCTAssertEqual(try names(in: workRoot), [])
        }
    }
}
