import AppKit
import Foundation
@preconcurrency import ScreenCaptureKit

enum AutoScrollCaptureError: LocalizedError, Equatable {
    /// ShotShot may not post the scroll events (no Accessibility permission).
    case postEventAccessDenied

    var errorDescription: String? {
        switch self {
        case .postEventAccessDenied:
            return NSLocalizedString("autoscroll.error.permission", comment: "")
        }
    }
}

/// Scroll capture in which ShotShot scrolls the app itself ("auto-scroll", experimental).
///
/// After the selection, it repeats: post scroll-wheel events at the center of the selection
/// for a fixed step (`stepFraction` of its height), wait until the screen settles
/// (`AutoScrollSettleDetector`), capture the selection, and find how far the content actually
/// moved (`AutoScrollTracker`). It stops at the end of the page (a step changes nothing), when
/// the user clicks Done or presses Enter (keeping what was captured) or Esc (cancelling), or at
/// `maxSteps` / `maxPixelHeight`. The kept frames are then composed (`AutoScrollComposer`).
///
/// The pointer is moved to the center of the selection before every step, because the window
/// server delivers scroll events to the window under the pointer, and the user may have moved
/// it. It is moved back where it was when the capture ends.
@MainActor
final class AutoScrollCaptureManager {
    enum EndReason: String, Sendable {
        case endOfPage
        case done
        case maxSteps
        case maxHeight
    }

    /// Fraction of the selection height scrolled per step. Leaves 30% overlap to verify the
    /// offset with, and keeps the number of steps low.
    static let stepFraction: CGFloat = 0.7
    static let minStepPoints = 20
    static let maxSteps = 100
    /// Height limit of the result, in pixels.
    static let maxPixelHeight = 30_000
    /// Wait after posting a step before the first capture, and between captures.
    static let initialSettleDelay: Duration = .milliseconds(80)
    static let captureInterval: Duration = .milliseconds(50)

    private var isCapturing = false
    private var overlayWindow: ScrollCaptureOverlayWindow?
    private var stopRequested = false
    private var cancelRequested = false

    /// Number of frames kept by the last finished capture, before composing.
    private(set) var lastFrameCount = 0
    /// Why the last finished capture stopped scrolling.
    private(set) var lastEndReason: EndReason?

    /// Runs an auto-scroll capture.
    /// - Parameters:
    ///   - preselected: The area to capture; nil lets the user select it interactively.
    ///   - autoFinishAfter: Finishes as if Done were clicked after this many seconds (a safety
    ///     limit for the Debug e2e automation); nil scrolls until the end of the page.
    ///   - requestPermission: Whether to ask the system for the posting permission when it is
    ///     missing (the automation does not, to keep system prompts off the screen).
    func startAutoScrollCapture(
        preselected: CaptureSelection? = nil,
        autoFinishAfter: TimeInterval? = nil,
        requestPermission: Bool = true
    ) async throws -> Screenshot {
        guard !isCapturing else { throw CaptureError.cancelled }
        guard AutoScrollEvents.hasPostAccess else {
            if requestPermission {
                // Lists ShotShot in the Accessibility settings, so the user only has to switch it on.
                AutoScrollEvents.requestPostAccess()
            }
            throw AutoScrollCaptureError.postEventAccessDenied
        }

        isCapturing = true
        stopRequested = false
        cancelRequested = false
        lastFrameCount = 0
        lastEndReason = nil
        var originalPointer: CGPoint?
        defer {
            if let originalPointer {
                AutoScrollEvents.restorePointer(to: originalPointer)
            }
            overlayWindow?.close()
            overlayWindow = nil
            isCapturing = false
        }

        let selection: CaptureSelection
        if let preselected {
            selection = preselected
        } else {
            selection = try await CaptureManager().selectArea()
        }
        NSLog("[AutoScroll] Area selected: %@", NSStringFromRect(selection.rect))

        showOverlay(for: selection)
        if let autoFinishAfter {
            Task { @MainActor [weak overlay = overlayWindow] in
                try? await Task.sleep(for: .seconds(autoFinishAfter))
                overlay?.finish()
            }
        }

        let filter = try await contentFilter(for: selection)
        let stepPoints = max(Self.minStepPoints, Int((selection.rect.height * Self.stepFraction).rounded()))
        let stepPixels = Int((CGFloat(stepPoints) * selection.scaleFactor).rounded())
        let displayBounds = CGDisplayBounds(selection.displayID)
        let center = CGPoint(x: displayBounds.minX + selection.rect.midX, y: displayBounds.minY + selection.rect.midY)
        NSLog("[AutoScroll] Step %d pt (%d px) at %@", stepPoints, stepPixels, NSStringFromPoint(center))

        var tracker = AutoScrollTracker(expectedStep: stepPixels)
        var images: [CGImage] = []
        let initial = try await capture(selection, filter: filter)
        guard let initialFrame = AutoScrollFrame(image: initial) else {
            throw CaptureError.captureFailedError("Failed to read the captured image")
        }
        tracker.add(initialFrame)
        images.append(initial)
        overlayWindow?.updateCaptureCount(images.count)

        originalPointer = AutoScrollEvents.pointerLocation
        let endReason = try await scrollToEnd(
            selection, filter: filter, stepPoints: stepPoints, center: center, tracker: &tracker, images: &images
        )

        if let originalPointer {
            AutoScrollEvents.restorePointer(to: originalPointer)
        }
        originalPointer = nil
        overlayWindow?.showProcessing()
        lastEndReason = endReason
        lastFrameCount = images.count
        NSLog(
            "[AutoScroll] Finished (%@): %d frames, offsets %@, bands %@",
            endReason.rawValue, images.count, String(describing: tracker.offsets), String(describing: tracker.bands)
        )

        let frames = images
        let offsets = tracker.offsets
        let bands = tracker.bands
        let composed = await Task.detached(priority: .userInitiated) {
            AutoScrollComposer.compose(images: frames, offsets: offsets, bands: bands)
        }.value
        guard let composed else {
            throw CaptureError.captureFailedError("Failed to compose the scroll capture")
        }

        let image = NSImage(
            cgImage: composed,
            size: NSSize(
                width: CGFloat(composed.width) / selection.scaleFactor,
                height: CGFloat(composed.height) / selection.scaleFactor
            )
        )
        return Screenshot(image: image, displayID: selection.displayID, scaleFactor: selection.scaleFactor)
    }

    /// Scrolls step by step, keeping each frame that scrolled, until the end of the page, Done,
    /// or a limit. Throws `CaptureError.cancelled` when the user cancels.
    private func scrollToEnd(
        _ selection: CaptureSelection,
        filter: SCContentFilter,
        stepPoints: Int,
        center: CGPoint,
        tracker: inout AutoScrollTracker,
        images: inout [CGImage]
    ) async throws -> EndReason {
        for _ in 0..<Self.maxSteps {
            if cancelRequested { throw CaptureError.cancelled }
            if stopRequested { return .done }
            AutoScrollEvents.movePointer(to: center)
            await AutoScrollEvents.scroll(by: stepPoints, at: center)

            guard let baseline = tracker.frames.last else { return .endOfPage }
            let settled = try await waitUntilSettled(selection, filter: filter, baseline: baseline)
            if cancelRequested { throw CaptureError.cancelled }
            if settled.decision == .unchanged { return .endOfPage }
            let outcome = tracker.add(settled.frame)
            NSLog("[AutoScroll] Step settled (%@): %@", String(describing: settled.decision), String(describing: outcome))
            switch outcome {
            case .scrolled, .unverified:
                images.append(settled.image)
                overlayWindow?.updateCaptureCount(images.count)
                overlayWindow?.showCaptureFlash()
            case .unchanged, .notScrolled:
                return stopRequested ? .done : .endOfPage
            }
            if tracker.composedHeight >= Self.maxPixelHeight { return .maxHeight }
        }
        return .maxSteps
    }

    private struct SettledCapture {
        let image: CGImage
        let frame: AutoScrollFrame
        let decision: AutoScrollSettleDetector.Decision
    }

    /// Captures until the screen settles after a step (see `AutoScrollSettleDetector`). When the
    /// user finishes or cancels meanwhile, returns the latest capture.
    private func waitUntilSettled(
        _ selection: CaptureSelection, filter: SCContentFilter, baseline: AutoScrollFrame
    ) async throws -> SettledCapture {
        var detector = AutoScrollSettleDetector(baseline: baseline)
        let start = ContinuousClock.now
        try await Task.sleep(for: Self.initialSettleDelay)
        while true {
            let image = try await capture(selection, filter: filter)
            guard let frame = AutoScrollFrame(image: image) else {
                throw CaptureError.captureFailedError("Failed to read the captured image")
            }
            let elapsed = ContinuousClock.now - start
            let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            let decision = detector.add(frame, elapsed: seconds)
            if decision != .waiting || stopRequested || cancelRequested {
                return SettledCapture(image: image, frame: frame, decision: decision)
            }
            try await Task.sleep(for: Self.captureInterval)
        }
    }

    private func showOverlay(for selection: CaptureSelection) {
        // The selection has a top-left origin (ScreenCaptureKit); windows use bottom-left.
        let screen = NSScreen.screens.first { $0.displayID == selection.displayID } ?? NSScreen.main
        let screenFrame = screen?.frame ?? .zero
        let selectionInScreen = NSRect(
            x: screenFrame.origin.x + selection.rect.origin.x,
            y: screenFrame.origin.y + screenFrame.height - selection.rect.origin.y - selection.rect.height,
            width: selection.rect.width,
            height: selection.rect.height
        )
        let overlay = ScrollCaptureOverlayWindow(
            selectionRect: selectionInScreen,
            screenFrame: screenFrame,
            badge: .autoScrollCount
        )
        overlay.onDone = { [weak self] in
            self?.stopRequested = true
        }
        overlay.onCancel = { [weak self] in
            self?.cancelRequested = true
        }
        overlay.makeKeyAndOrderFront()
        // Makes the badge key, so Enter and Esc reach it. Scroll events go to the window under
        // the pointer, active or not.
        NSApp.activate()
        overlayWindow = overlay
    }

    /// The display of the selection without ShotShot's own windows.
    private func contentFilter(for selection: CaptureSelection) async throws -> SCContentFilter {
        let content = try await SCShareableContent.current
        guard let display = content.displays.first(where: { $0.displayID == selection.displayID }) else {
            throw CaptureError.noDisplayFound
        }
        return SCContentFilter(display: display, excludingWindows: content.ownWindows)
    }

    private func capture(_ selection: CaptureSelection, filter: SCContentFilter) async throws -> CGImage {
        let config = SCStreamConfiguration()
        config.sourceRect = selection.rect
        config.width = selection.pixelWidth
        config.height = selection.pixelHeight
        config.scalesToFit = false
        config.showsCursor = false
        config.captureResolution = .best
        config.colorSpaceName = CGColorSpace.sRGB  // default is the display's space (often P3), tagged as DeviceRGB
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}
