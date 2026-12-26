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
        // contentRect is the window frame without its shadow. When the shadow is kept and the
        // output is only frame-sized, ScreenCaptureKit shrinks window and shadow to fit, so
        // capture onto a canvas with room for the shadow and crop to what was drawn.
        let pointSize = canvasPointSize(frameSize: filter.contentRect.size, includeShadow: includeShadow)
        let pixelSize = pixelSize(pointSize: pointSize, scale: scale)

        let config = SCStreamConfiguration()
        config.width = Int(pixelSize.width)
        config.height = Int(pixelSize.height)
        config.colorSpaceName = CGColorSpace.sRGB
        config.scalesToFit = false
        config.showsCursor = false
        config.captureResolution = .best
        config.shouldBeOpaque = false
        config.ignoreShadowsSingleWindow = !includeShadow
        // Capture the whole window even where it extends past the display edge.
        config.ignoreGlobalClipSingleWindow = true

        var image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        if includeShadow, let cropped = croppedToVisibleContent(image) {
            image = cropped
        }
        NSLog("[WindowCapture] Captured window %u: %dx%d (scale %.1f)", windowID, image.width, image.height, scale)

        let imageScale = max(scale, 1)
        let nsImage = NSImage(
            cgImage: image,
            size: NSSize(width: CGFloat(image.width) / imageScale, height: CGFloat(image.height) / imageScale)
        )
        return Screenshot(image: nsImage, displayID: displayID, scaleFactor: imageScale)
    }

    /// Extra room on each side for the window shadow, in points. macOS window shadows reach
    /// about 55 pt sideways and 70 pt below; the canvas is cropped afterwards.
    nonisolated static let shadowMargin: CGFloat = 120

    nonisolated static func canvasPointSize(frameSize: CGSize, includeShadow: Bool) -> CGSize {
        guard includeShadow else { return frameSize }
        return CGSize(width: frameSize.width + shadowMargin * 2, height: frameSize.height + shadowMargin * 2)
    }

    /// Crops an image to the bounding box of its non-transparent pixels, or nil if it is fully
    /// transparent or reading it fails.
    nonisolated static func croppedToVisibleContent(_ image: CGImage) -> CGImage? {
        guard let bounds = visibleBounds(of: image) else { return nil }
        return image.cropping(to: bounds)
    }

    /// The bounding box (top-left origin, pixels) of pixels with any alpha.
    nonisolated static func visibleBounds(of image: CGImage) -> CGRect? {
        let width = image.width
        let height = image.height
        var alpha = [UInt8](repeating: 0, count: width * height)
        let drawn = alpha.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        var minX = width, minY = height, maxX = -1, maxY = -1
        for row in 0..<height {
            let offset = row * width
            for column in 0..<width where alpha[offset + column] != 0 {
                minX = min(minX, column)
                maxX = max(maxX, column)
                minY = min(minY, row)
                maxY = max(maxY, row)
            }
        }
        guard maxX >= 0 else { return nil }
        // The bitmap's first row is the top of the image.
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }
}
