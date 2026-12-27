import AppKit
import Foundation
@preconcurrency import ScreenCaptureKit

/// The experimental "tracking" scroll capture (issue #131): captures the selection
/// continuously while the user scrolls, and stitches the page on the way.
@MainActor
final class ScrollTrackingManager {
    struct Result {
        let screenshot: Screenshot
        /// Number of frames that were compared.
        let frameCount: Int
        /// What was last on screen could not be matched and is not in the image.
        let isIncomplete: Bool
    }

    private enum Ending {
        case done
        case cancelled
        case streamStopped
    }

    private let captureManager = CaptureManager()
    private var isCapturing = false

    /// Captures a scrolled area until the user finishes.
    /// - Parameters:
    ///   - preselected: The area to capture; nil lets the user select it interactively.
    ///   - autoFinishAfter: Finishes as if Done were clicked after this many seconds
    ///     (the Debug e2e automation uses this); nil waits for the user.
    func capture(preselected: CaptureSelection? = nil, autoFinishAfter: TimeInterval? = nil) async throws -> Result {
        guard !isCapturing else { throw CaptureError.cancelled }
        isCapturing = true
        defer { isCapturing = false }

        let selection: CaptureSelection
        if let preselected {
            selection = preselected
        } else {
            selection = try await captureManager.selectArea()
        }
        NSLog("[ScrollTrackingManager] Area selected: %@", NSStringFromRect(selection.rect))

        // Show the overlay first, so that it can be excluded from the capture.
        let (endings, ending) = AsyncStream.makeStream(of: Ending.self)
        let overlay = try makeOverlay(for: selection)
        overlay.onDone = { ending.yield(.done) }
        overlay.onCancel = { ending.yield(.cancelled) }
        overlay.makeKeyAndOrderFront()
        defer { overlay.close() }
        NSApp.activate(ignoringOtherApps: true)

        let filter = try await makeFilter(for: selection)
        let configuration = Self.makeConfiguration(for: selection)
        let output = ScrollTrackingStream(
            onProgress: { [weak overlay] progress in
                Task { @MainActor in
                    overlay?.showProgress(pageHeight: progress.pageHeight, isLost: progress.isLost)
                }
            },
            onStop: { _ in ending.yield(.streamStopped) }
        )
        let stream = SCStream(filter: filter, configuration: configuration, delegate: output)
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
        try await stream.startCapture()
        NSLog("[ScrollTrackingManager] Stream started")

        if let autoFinishAfter {
            Task { @MainActor [weak overlay] in
                try? await Task.sleep(nanoseconds: UInt64(autoFinishAfter * 1_000_000_000))
                overlay?.finish()
            }
        }

        var reason = Ending.cancelled
        for await first in endings {
            reason = first
            break
        }
        if reason != .streamStopped {
            do {
                try await stream.stopCapture()
            } catch {
                NSLog("[ScrollTrackingManager] Failed to stop the stream: %@", error.localizedDescription)
            }
        }
        guard reason != .cancelled else { throw CaptureError.cancelled }

        // The stream may have dropped the very last change. Look once more at what is on screen.
        var lastImage: CGImage?
        do {
            lastImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch {
            NSLog("[ScrollTrackingManager] Failed to capture the final image: %@", error.localizedDescription)
        }
        let result = await output.finish(lastImage: lastImage)
        NSLog(
            "[ScrollTrackingManager] %d frames, page height %d px, last frame missing: %d",
            result.frameCount, result.page?.height ?? 0, result.isLastFrameMissing ? 1 : 0
        )
        guard let image = result.page?.makeCGImage() else {
            throw CaptureError.captureFailedError("Failed to stitch images")
        }
        return Result(
            screenshot: Self.makeScreenshot(image, selection: selection),
            frameCount: result.frameCount,
            isIncomplete: result.isLastFrameMissing || reason == .streamStopped
        )
    }

    private func makeOverlay(for selection: CaptureSelection) throws -> ScrollCaptureOverlayWindow {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == selection.displayID }) else {
            throw CaptureError.noDisplayFound
        }
        // From top-left origin (ScreenCaptureKit) to bottom-left origin (NSWindow).
        let frame = screen.frame
        let rect = CGRect(
            x: frame.minX + selection.rect.minX,
            y: frame.maxY - selection.rect.maxY,
            width: selection.rect.width,
            height: selection.rect.height
        )
        return ScrollCaptureOverlayWindow(selectionRect: rect, screenFrame: frame, badge: .pageHeight)
    }

    private func makeFilter(for selection: CaptureSelection) async throws -> SCContentFilter {
        let content = try await SCShareableContent.current
        guard let display = content.displays.first(where: { $0.displayID == selection.displayID }) else {
            throw CaptureError.noDisplayFound
        }
        return SCContentFilter(display: display, excludingWindows: content.ownWindows)
    }

    /// Up to 30 frames per second at full resolution, without the cursor.
    nonisolated static func makeConfiguration(for selection: CaptureSelection) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = selection.rect
        configuration.width = selection.pixelWidth
        configuration.height = selection.pixelHeight
        configuration.scalesToFit = false
        configuration.showsCursor = false
        configuration.captureResolution = .best
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        // Room for a few frames while one takes longer to place.
        configuration.queueDepth = 6
        return configuration
    }

    private static func makeScreenshot(_ image: CGImage, selection: CaptureSelection) -> Screenshot {
        let size = NSSize(
            width: CGFloat(image.width) / selection.scaleFactor,
            height: CGFloat(image.height) / selection.scaleFactor
        )
        return Screenshot(
            image: NSImage(cgImage: image, size: size),
            displayID: selection.displayID,
            scaleFactor: selection.scaleFactor
        )
    }
}
