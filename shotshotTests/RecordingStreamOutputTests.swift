import AVFoundation
import Foundation
import Testing
@testable import ShotShot

struct RecordingStreamOutputTests {
    private static func sample(_ pixelBuffer: CVPixelBuffer, at time: CMTime) throws -> CMSampleBuffer {
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixelBuffer, formatDescriptionOut: &format)
        let description = try #require(format)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: pixelBuffer, formatDescription: description, sampleTiming: &timing, sampleBufferOut: &sample
        )
        return try #require(sample)
    }

    /// The stream sends a frame only when the screen changes: a recording of a still screen
    /// gets one frame, and must still last until it was stopped.
    @Test func aStillScreenLastsUntilTheRecordingStops() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("still-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let recording = try RecordingManager.makeAssetWriter(outputURL: url, width: 64, height: 64)
        #expect(recording.writer.startWriting())

        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
        let pixelBuffer = try #require(buffer)

        let output = RecordingStreamOutput(
            writer: recording.writer, videoInput: recording.input, pixelBufferAdaptor: recording.adaptor
        ) { _ in }
        let start = CMTime(seconds: 100, preferredTimescale: 600)
        output.append(try Self.sample(pixelBuffer, at: start))
        output.appendFinalFrame(at: start + CMTime(seconds: 3, preferredTimescale: 600))
        recording.input.markAsFinished()
        await recording.writer.finishWriting()
        #expect(recording.writer.status == .completed)

        let duration = try await AVURLAsset(url: url).load(.duration)
        #expect(abs(duration.seconds - 3) < 0.1, "duration \(duration.seconds) s")
    }
}
