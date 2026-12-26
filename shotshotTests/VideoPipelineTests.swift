import AVFoundation
import CoreVideo
import ImageIO
import ScreenCaptureKit
import Testing
@testable import ShotShot

/// Exercises the recording writer and GIF export with synthetic frames
/// (no Screen Recording permission needed).
struct VideoPipelineTests {
    private static let width = 160
    private static let height = 120
    private static let fps: Int32 = 10
    private static let frameCount = 20  // 2 seconds

    private static func temporaryURL(_ ext: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("shotshot-test-\(UUID().uuidString)")
            .appendingPathExtension(ext)
    }

    /// Writes `frameCount` solid-color frames with the app's recording writer.
    private static func writeTestMovie() async throws -> URL {
        let url = temporaryURL("mp4")
        let recordingWriter = try RecordingManager.makeAssetWriter(outputURL: url, width: width, height: height)
        let writer = recordingWriter.writer
        let input = recordingWriter.input
        let adaptor = recordingWriter.adaptor
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        for index in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixelBuffer = try #require(buffer)
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            let base = try #require(CVPixelBufferGetBaseAddress(pixelBuffer))
            memset(base, Int32(index * 12), CVPixelBufferGetDataSize(pixelBuffer))
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            let time = CMTime(value: CMTimeValue(index), timescale: fps)
            #expect(adaptor.append(pixelBuffer, withPresentationTime: time))
        }

        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
        return url
    }

    @Test func recordingWriterProducesH264InAnMP4Container() async throws {
        let url = try await Self.writeTestMovie()
        defer { try? FileManager.default.removeItem(at: url) }

        // ISO base media file: bytes 4..<8 are "ftyp", followed by a non-QuickTime brand.
        let header = try FileHandle(forReadingFrom: url).read(upToCount: 12) ?? Data()
        #expect(String(bytes: header[4..<8], encoding: .ascii) == "ftyp")
        #expect(String(bytes: header[8..<12], encoding: .ascii) != "qt  ")

        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let formats = try await track.load(.formatDescriptions)
        #expect(formats.first.map(CMFormatDescriptionGetMediaSubType) == kCMVideoCodecType_H264)
        let size = try await track.load(.naturalSize)
        #expect(size == CGSize(width: Self.width, height: Self.height))
    }

    @Test func gifExportSamplesFramesAndScalesDown() async throws {
        let movie = try await Self.writeTestMovie()
        let gif = Self.temporaryURL("gif")
        defer {
            try? FileManager.default.removeItem(at: movie)
            try? FileManager.default.removeItem(at: gif)
        }

        try await VideoExporter.convertMP4ToGIF(source: movie, destination: gif, fps: 5, maxWidth: 80)

        let source = try #require(CGImageSourceCreateWithURL(gif as CFURL, nil))
        let count = CGImageSourceGetCount(source)
        #expect((9...10).contains(count), "2 s at 5 fps should give about 10 frames, got \(count)")
        let firstFrame = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(firstFrame.width == 80)
        #expect(firstFrame.height == 60)
    }

    @Test func codecIsH264UnlessTheSizeExceedsItsLimit() {
        #expect(RecordingManager.codec(width: 1920, height: 1080) == .h264)
        #expect(RecordingManager.codec(width: 4096, height: 2304) == .h264)
        #expect(RecordingManager.codec(width: 1080, height: 1920) == .h264)
        #expect(RecordingManager.codec(width: 5120, height: 1440) == .hevc)
        #expect(RecordingManager.codec(width: 3000, height: 3000) == .hevc)
    }

    // MARK: - Audio

    private struct TestAudioFormat {
        let sampleRate: Int
        let channels: Int
    }

    /// A PCM sample buffer holding a sine tone, interleaved Float32.
    private static func makeAudioSampleBuffer(
        startFrame: Int,
        frameCount: Int,
        sampleRate: Int,
        channels: Int
    ) throws -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: Float64(sampleRate),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(4 * channels),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(4 * channels),
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format
        )

        var samples = [Float](repeating: 0, count: frameCount * channels)
        for frame in 0..<frameCount {
            let value = Float(sin(2 * Double.pi * 440 * Double(startFrame + frame) / Double(sampleRate))) * 0.5
            for channel in 0..<channels {
                samples[frame * channels + channel] = value
            }
        }
        let byteCount = samples.count * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: byteCount, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        )
        let blockBuffer = try #require(block)
        samples.withUnsafeBytes { bytes in
            _ = CMBlockBufferReplaceDataBytes(
                with: bytes.baseAddress!, blockBuffer: blockBuffer, offsetIntoDestination: 0, dataLength: byteCount
            )
        }

        var sampleBuffer: CMSampleBuffer?
        let status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: try #require(format),
            sampleCount: frameCount,
            presentationTimeStamp: CMTime(value: CMTimeValue(startFrame), timescale: CMTimeScale(sampleRate)),
            packetDescriptions: nil,
            sampleBufferOut: &sampleBuffer
        )
        #expect(status == noErr)
        return try #require(sampleBuffer)
    }

    private static func waitUntilReady(_ input: AVAssetWriterInput) async throws {
        for _ in 0..<400 where !input.isReadyForMoreMediaData {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        #expect(input.isReadyForMoreMediaData)
    }

    /// Writes 2 s of video with interleaved audio the way a live recording does: the session
    /// starts at the first video frame's timestamp (here 100 s on the capture clock), system
    /// audio is 48 kHz stereo, and the microphone is 44.1 kHz mono.
    private static func writeTestMovieWithAudio(options: RecordingOptions) async throws -> URL {
        let url = temporaryURL("mp4")
        let recordingWriter = try RecordingManager.makeAssetWriter(
            outputURL: url, width: width, height: height, options: options
        )
        let writer = recordingWriter.writer
        #expect(writer.startWriting())
        let start = CMTime(value: 100, timescale: 1)
        writer.startSession(atSourceTime: start)

        let formats: [RecordingAudioSource: TestAudioFormat] = [
            .system: TestAudioFormat(sampleRate: 48_000, channels: 2),
            .microphone: TestAudioFormat(sampleRate: 44_100, channels: 1)
        ]
        for index in 0..<frameCount {
            try await waitUntilReady(recordingWriter.input)
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixelBuffer = try #require(buffer)
            let time = start + CMTime(value: CMTimeValue(index), timescale: fps)
            #expect(recordingWriter.adaptor.append(pixelBuffer, withPresentationTime: time))

            for (source, input) in recordingWriter.audioInputs {
                let format = try #require(formats[source])
                let sampleRate = format.sampleRate
                let framesPerVideoFrame = sampleRate / Int(fps)
                let startFrame = 100 * sampleRate + index * framesPerVideoFrame
                let sample = try makeAudioSampleBuffer(
                    startFrame: startFrame, frameCount: framesPerVideoFrame, sampleRate: sampleRate, channels: format.channels
                )
                try await waitUntilReady(input)
                #expect(input.append(sample), "append \(source) audio: \(String(describing: writer.error))")
            }
        }

        recordingWriter.input.markAsFinished()
        recordingWriter.audioInputs.values.forEach { $0.markAsFinished() }
        await writer.finishWriting()
        #expect(writer.status == .completed, "\(String(describing: writer.error))")
        return url
    }

    @Test func recordingWithAudioHasAnAACTrackPerSource() async throws {
        let options = RecordingOptions(recordsSystemAudio: true, recordsMicrophone: true)
        let url = try await Self.writeTestMovieWithAudio(options: options)
        defer { try? FileManager.default.removeItem(at: url) }

        let asset = AVURLAsset(url: url)
        #expect(try await asset.loadTracks(withMediaType: .video).count == 1)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        #expect(audioTracks.count == 2)
        for track in audioTracks {
            let formats = try await track.load(.formatDescriptions)
            #expect(formats.first.map(CMFormatDescriptionGetMediaSubType) == kAudioFormatMPEG4AAC)
            let range = try await track.load(.timeRange)
            // Audio starts with the session (at 0 in the file), in sync with the video.
            #expect(abs(range.start.seconds) < 0.05, "audio starts at \(range.start.seconds)")
            #expect(abs(range.duration.seconds - 2) < 0.1, "audio lasts \(range.duration.seconds)")
        }
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - 2) < 0.15, "movie lasts \(duration)")
    }

    @Test func recordingWithOnlySystemAudioHasOneAudioTrack() async throws {
        let url = try await Self.writeTestMovieWithAudio(options: RecordingOptions(recordsSystemAudio: true))
        defer { try? FileManager.default.removeItem(at: url) }

        let asset = AVURLAsset(url: url)
        #expect(try await asset.loadTracks(withMediaType: .audio).count == 1)
    }

    @Test func recordingWithoutAudioHasNoAudioTrack() async throws {
        let url = try await Self.writeTestMovieWithAudio(options: RecordingOptions())
        defer { try? FileManager.default.removeItem(at: url) }

        let asset = AVURLAsset(url: url)
        #expect(try await asset.loadTracks(withMediaType: .video).count == 1)
        #expect(try await asset.loadTracks(withMediaType: .audio).isEmpty)
    }

    @Test func gifExportIgnoresAudio() async throws {
        let movie = try await Self.writeTestMovieWithAudio(options: RecordingOptions(recordsSystemAudio: true))
        let gif = Self.temporaryURL("gif")
        defer {
            try? FileManager.default.removeItem(at: movie)
            try? FileManager.default.removeItem(at: gif)
        }

        try await VideoExporter.convertMP4ToGIF(source: movie, destination: gif, fps: 5, maxWidth: 0)

        let source = try #require(CGImageSourceCreateWithURL(gif as CFURL, nil))
        #expect((9...10).contains(CGImageSourceGetCount(source)))
    }

    // MARK: - Stream configuration

    @Test func streamConfigurationDefaultsCaptureOnlyTheScreen() {
        let rect = CGRect(x: 10, y: 20, width: 320, height: 240)
        let config = RecordingManager.makeStreamConfiguration(
            sourceRect: rect, width: 320, height: 240, options: RecordingOptions()
        )
        #expect(config.sourceRect == rect)
        #expect(config.width == 320)
        #expect(config.height == 240)
        #expect(config.pixelFormat == kCVPixelFormatType_32BGRA)
        #expect(config.showsCursor)
        #expect(!config.showMouseClicks)
        #expect(!config.capturesAudio)
        #expect(!config.captureMicrophone)
    }

    @Test func streamConfigurationFollowsTheOptions() {
        let options = RecordingOptions(recordsSystemAudio: true, recordsMicrophone: true, showsMouseClicks: true)
        let config = RecordingManager.makeStreamConfiguration(
            sourceRect: CGRect(x: 0, y: 0, width: 160, height: 160), width: 160, height: 160, options: options
        )
        #expect(config.showMouseClicks)
        #expect(config.capturesAudio)
        #expect(config.excludesCurrentProcessAudio)
        #expect(config.sampleRate == 48_000)
        #expect(config.channelCount == 2)
        #expect(config.captureMicrophone)
        #expect(config.microphoneCaptureDeviceID == nil, "uses the default microphone")
    }

    @Test func audioSourcesFollowTheOptions() {
        #expect(RecordingOptions().audioSources.isEmpty)
        #expect(RecordingOptions(recordsMicrophone: true).audioSources == [.microphone])
        #expect(RecordingOptions(recordsSystemAudio: true, recordsMicrophone: true).audioSources == [.system, .microphone])
    }

    @Test func gifExportWithoutWidthLimitKeepsTheRecordedSize() async throws {
        let movie = try await Self.writeTestMovie()
        let gif = Self.temporaryURL("gif")
        defer {
            try? FileManager.default.removeItem(at: movie)
            try? FileManager.default.removeItem(at: gif)
        }

        try await VideoExporter.convertMP4ToGIF(source: movie, destination: gif, fps: 10, maxWidth: 0)

        let source = try #require(CGImageSourceCreateWithURL(gif as CFURL, nil))
        #expect((19...20).contains(CGImageSourceGetCount(source)), "2 s at 10 fps")
        let firstFrame = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(firstFrame.width == Self.width)
        #expect(firstFrame.height == Self.height)
    }
}
