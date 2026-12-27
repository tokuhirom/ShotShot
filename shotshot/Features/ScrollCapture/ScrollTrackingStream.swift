import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import ScreenCaptureKit

/// Receives the frames of a scroll capture from an `SCStream` and feeds them to a
/// `ScrollPageTracker`, one after the other, on its own queue.
///
/// While a frame is being placed, ScreenCaptureKit keeps the following ones in the stream's
/// queue (`SCStreamConfiguration.queueDepth`) and drops frames only when that is full.
///
/// `@unchecked Sendable`: the mutable state is only touched on `queue`.
final class ScrollTrackingStream: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    /// The queue to register this output with.
    let queue = DispatchQueue(label: "com.shotshot.scroll-tracking", qos: .userInitiated)

    private let onProgress: @Sendable (ScrollPageTracker.Progress) -> Void
    private let onStop: @Sendable (Error) -> Void
    private let tracker = ScrollPageTracker()
    private var frameCount = 0

    /// - Parameters:
    ///   - onProgress: called on `queue` when the progress changed.
    ///   - onStop: called when the system stopped the stream (e.g. the display went away).
    init(
        onProgress: @escaping @Sendable (ScrollPageTracker.Progress) -> Void,
        onStop: @escaping @Sendable (Error) -> Void
    ) {
        self.onProgress = onProgress
        self.onStop = onStop
        super.init()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid, Self.hasNewContent(sampleBuffer),
              let pixelBuffer = sampleBuffer.imageBuffer, let frame = ScrollFrame(pixelBuffer: pixelBuffer) else { return }
        add(frame)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        NSLog("[ScrollTrackingStream] Stream stopped: %@", error.localizedDescription)
        onStop(error)
    }

    /// The stream also reports when nothing changed, without an image.
    private static func hasNewContent(_ sampleBuffer: CMSampleBuffer) -> Bool {
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]]
        guard let status = attachments?.first?[.status] as? Int else { return false }
        return SCFrameStatus(rawValue: status) == .complete
    }

    private func add(_ frame: ScrollFrame) {
        frameCount += 1
        let before = tracker.progress
        let progress = tracker.add(frame)
        if progress != before {
            onProgress(progress)
        }
    }

    struct Result: Sendable {
        let page: ScrollPageImage?
        let frameCount: Int
        /// The last frame could not be placed, so the page ends before what was last on screen.
        let isLastFrameMissing: Bool
    }

    /// Puts the page together after the frames received so far, and `lastImage`, were placed.
    /// Call it once, after the stream stopped.
    func finish(lastImage: CGImage?) async -> Result {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                if let lastImage, let frame = ScrollFrame(image: lastImage) {
                    add(frame)
                }
                continuation.resume(returning: Result(
                    page: tracker.finish(),
                    frameCount: frameCount,
                    isLastFrameMissing: tracker.progress.isLastFrameMissing
                ))
            }
        }
    }
}

// MARK: - Images

extension ScrollFrame {
    /// A frame from a BGRA pixel buffer.
    convenience init?(pixelBuffer: CVPixelBuffer) {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        self.init(
            bgra: base,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
            width: CVPixelBufferGetWidth(pixelBuffer),
            height: CVPixelBufferGetHeight(pixelBuffer)
        )
    }

    /// A frame from an image in any format.
    convenience init?(image: CGImage) {
        guard let context = CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: ScrollPageImage.colorSpace,
            bitmapInfo: ScrollPageImage.bitmapInfo
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let data = context.data else { return nil }
        self.init(bgra: data, bytesPerRow: context.bytesPerRow, width: image.width, height: image.height)
    }
}

extension ScrollPageImage {
    /// The frames are captured in sRGB.
    static var colorSpace: CGColorSpace { CGColorSpace(name: CGColorSpace.sRGB)! }
    /// BGRA in memory, opaque.
    static let bitmapInfo = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    func makeCGImage() -> CGImage? {
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: Self.colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: Self.bitmapInfo),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}
