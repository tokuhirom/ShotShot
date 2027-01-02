import AVFoundation
import Foundation
@preconcurrency import ScreenCaptureKit

final class RecordingStreamOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor
    private let onError: @Sendable (Error) -> Void
    private var sessionStarted = false
    /// The last frame appended and its time, to repeat it when the recording stops. The stream
    /// sends a frame only when the screen changes, so without it a recording of a still screen
    /// would end at its first frame.
    private var lastPixelBuffer: CVPixelBuffer?
    private var lastTimestamp = CMTime.invalid
    private let lock = NSLock()

    init(
        writer: AVAssetWriter,
        videoInput: AVAssetWriterInput,
        pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor,
        onError: @escaping @Sendable (Error) -> Void
    ) {
        self.writer = writer
        self.videoInput = videoInput
        self.pixelBufferAdaptor = pixelBufferAdaptor
        self.onError = onError
        super.init()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        append(sampleBuffer)
    }

    /// Writes one screen sample: starts the session at the first one, appends its frame.
    func append(_ sampleBuffer: CMSampleBuffer) {
        guard sampleBuffer.isValid else {
            NSLog("[RecordingStreamOutput] Invalid sample buffer")
            return
        }
        guard writer.status == .writing else {
            if writer.status == .failed, let error = writer.error {
                logWriterError(prefix: "[RecordingStreamOutput] Writer failed before append", error: error)
                onError(error)
            } else {
                NSLog("[RecordingStreamOutput] Writer not in writing state: %ld", writer.status.rawValue)
            }
            return
        }

        lock.lock()
        defer { lock.unlock() }

        if !sessionStarted {
            let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            writer.startSession(atSourceTime: timestamp)
            sessionStarted = true
            logSampleBufferSummary(prefix: "[RecordingStreamOutput] First sample", sampleBuffer: sampleBuffer)
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            NSLog("[RecordingStreamOutput] Sample buffer does not contain an image buffer, skipping")
            return
        }

        if videoInput.isReadyForMoreMediaData {
            let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            if pixelBufferAdaptor.append(pixelBuffer, withPresentationTime: timestamp) {
                lastPixelBuffer = pixelBuffer
                lastTimestamp = timestamp
            } else {
                if let error = writer.error {
                    logWriterError(prefix: "[RecordingStreamOutput] Failed to append pixel buffer", error: error)
                    onError(error)
                } else {
                    let error = NSError(
                        domain: "RecordingStreamOutput",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "Failed to append pixel buffer with unknown writer error"]
                    )
                    NSLog("[RecordingStreamOutput] Failed to append pixel buffer: %@", error.localizedDescription)
                    onError(error)
                }
            }
        } else {
            NSLog("[RecordingStreamOutput] Video input not ready for more data")
        }
    }

    /// Appends the last frame again at `end` (a host clock time, like the stream's
    /// timestamps) and ends the session there, so the video lasts until the recording stopped
    /// even when the screen did not change before then. Call it after the stream has stopped.
    func appendFinalFrame(at end: CMTime) {
        lock.lock()
        defer { lock.unlock() }
        guard sessionStarted, writer.status == .writing, let pixelBuffer = lastPixelBuffer,
              lastTimestamp.isValid, end > lastTimestamp, videoInput.isReadyForMoreMediaData else {
            return
        }
        if pixelBufferAdaptor.append(pixelBuffer, withPresentationTime: end) {
            // Without it, the repeated frame would last as long as the gap before it.
            writer.endSession(atSourceTime: end)
            NSLog("[RecordingStreamOutput] Repeated the last frame at the end (%.2f s after it)", (end - lastTimestamp).seconds)
        } else {
            NSLog("[RecordingStreamOutput] Failed to repeat the last frame: %@", writer.error?.localizedDescription ?? "unknown")
        }
        lastPixelBuffer = nil
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        logWriterError(prefix: "[RecordingStreamOutput] Stream stopped with error", error: error)
        onError(error)
    }

    private func logWriterError(prefix: String, error: Error) {
        let nsError = error as NSError
        NSLog("%@ (domain=%@ code=%ld): %@ userInfo=%@", prefix, nsError.domain, nsError.code, nsError.localizedDescription, nsError.userInfo as NSDictionary)
    }

    private func logSampleBufferSummary(prefix: String, sampleBuffer: CMSampleBuffer) {
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let duration = CMSampleBufferGetDuration(sampleBuffer)
        var mediaSubType: FourCharCode = 0
        if let format = CMSampleBufferGetFormatDescription(sampleBuffer) {
            mediaSubType = CMFormatDescriptionGetMediaSubType(format)
        }
        let fourCC = String(format: "%c%c%c%c",
                            (mediaSubType >> 24) & 0xFF,
                            (mediaSubType >> 16) & 0xFF,
                            (mediaSubType >> 8) & 0xFF,
                            mediaSubType & 0xFF)
        NSLog("%@ pts=%@ duration=%@ mediaSubType=%@", prefix, String(describing: timestamp), String(describing: duration), fourCC)
    }
}
