import AppKit
import Foundation
@preconcurrency import ScreenCaptureKit

/// Captures a single window by itself through ScreenCaptureKit: only that window's
/// pixels (not whatever overlaps it), with its rounded corners and, optionally, its drop
/// shadow on a transparent background.
enum WindowCapture {
    /// The element whose window ID matches, or nil when the window is gone.
    /// Generic so the matching can be tested without real `SCWindow`s.
    nonisolated static func element<Element>(
        withWindowID windowID: CGWindowID,
        in elements: [Element],
        windowIDOf: (Element) -> CGWindowID
    ) -> Element? {
        elements.first { windowIDOf($0) == windowID }
    }

    /// Output pixel size for content of `pointSize` points at `scale` pixels per point,
    /// rounded up so the edges (e.g. the shadow) are never cut off. At least 1x1.
    nonisolated static func pixelSize(pointSize: CGSize, scale: CGFloat) -> CGSize {
        let scale = max(scale, 1)
        return CGSize(
            width: max(1, (pointSize.width * scale).rounded(.up)),
            height: max(1, (pointSize.height * scale).rounded(.up))
        )
    }

    /// Captures the on-screen window `windowID`. Returns nil when it no longer exists,
    /// so the caller can fall back to a region capture.
    nonisolated static func capture(
        windowID: CGWindowID,
        displayID: CGDirectDisplayID,
        includeShadow: Bool
    ) async throws -> Screenshot? {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let window = element(withWindowID: windowID, in: content.windows, windowIDOf: { $0.windowID }) else {
            NSLog("[WindowCapture] Window %u not found", windowID)
            return nil
        }

        let filter = SCContentFilter(desktopIndependentWindow: window)
        // contentRect is the captured area in points (including the shadow when it is kept),
        // pointPixelScale the backing scale of the display the window is on.
        let scale = CGFloat(filter.pointPixelScale)
        let pointSize = filter.contentRect.size
        let pixelSize = pixelSize(pointSize: pointSize, scale: scale)

        let config = SCStreamConfiguration()
        config.width = Int(pixelSize.width)
        config.height = Int(pixelSize.height)
        config.scalesToFit = false
        config.showsCursor = false
        config.captureResolution = .best
        config.shouldBeOpaque = false
        config.ignoreShadowsSingleWindow = !includeShadow
        // Capture the whole window even where it extends past the display edge.
        config.ignoreGlobalClipSingleWindow = true

        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        NSLog("[WindowCapture] Captured window %u: %dx%d (scale %.1f)", windowID, image.width, image.height, scale)

        let imageScale = max(scale, 1)
        let nsImage = NSImage(
            cgImage: image,
            size: NSSize(width: CGFloat(image.width) / imageScale, height: CGFloat(image.height) / imageScale)
        )
        return Screenshot(image: nsImage, displayID: displayID, scaleFactor: imageScale)
    }
}
