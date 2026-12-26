import CoreGraphics
import Foundation
import ScreenCaptureKit
import Testing
@testable import ShotShot

struct WindowCaptureTests {
    private struct FakeWindow: Equatable {
        let windowID: CGWindowID
        let title: String
    }

    @Test func picksTheWindowWithTheMatchingID() {
        let windows = [
            FakeWindow(windowID: 10, title: "a"),
            FakeWindow(windowID: 42, title: "b"),
            FakeWindow(windowID: 7, title: "c")
        ]
        let found = WindowCapture.element(withWindowID: 42, in: windows, windowIDOf: { $0.windowID })
        #expect(found == FakeWindow(windowID: 42, title: "b"))
    }

    @Test func returnsNilWhenTheWindowIsGone() {
        let windows = [FakeWindow(windowID: 10, title: "a")]
        #expect(WindowCapture.element(withWindowID: 99, in: windows, windowIDOf: { $0.windowID }) == nil)
        #expect(WindowCapture.element(withWindowID: 1, in: [FakeWindow](), windowIDOf: { $0.windowID }) == nil)
    }

    @Test func pixelSizeIsPointsTimesScale() {
        #expect(WindowCapture.pixelSize(pointSize: CGSize(width: 800, height: 600), scale: 2)
            == CGSize(width: 1600, height: 1200))
        #expect(WindowCapture.pixelSize(pointSize: CGSize(width: 800, height: 600), scale: 1)
            == CGSize(width: 800, height: 600))
    }

    @Test func pixelSizeRoundsUpFractionalEdges() {
        // Shadowed window frames are often fractional in points.
        #expect(WindowCapture.pixelSize(pointSize: CGSize(width: 100.25, height: 50.5), scale: 2)
            == CGSize(width: 201, height: 101))
    }

    @Test func pixelSizeIsNeverEmptyOrBelowOneScale() {
        #expect(WindowCapture.pixelSize(pointSize: .zero, scale: 2) == CGSize(width: 1, height: 1))
        #expect(WindowCapture.pixelSize(pointSize: CGSize(width: 10, height: 10), scale: 0)
            == CGSize(width: 10, height: 10))
    }
}

struct OverlaySelectionTests {
    private let screenHeight: CGFloat = 1000

    @Test func clickOnAHighlightedWindowSelectsThatWindow() throws {
        let windowRect = CGRect(x: 100, y: 200, width: 300, height: 400)
        let selection = try #require(OverlaySelection.resolve(
            dragRect: CGRect(x: 150, y: 250, width: 0, height: 0),
            isDragging: false,
            highlightedRect: windowRect,
            highlightedWindowID: 42,
            screenHeight: screenHeight
        ))
        #expect(selection.windowID == 42)
        #expect(selection.localRect == windowRect)
        // Flipped to a top-left origin: 1000 - 200 - 400 = 400.
        #expect(selection.rect == CGRect(x: 100, y: 400, width: 300, height: 400))
    }

    @Test func dragSelectsARegionEvenOverAHighlightedWindow() throws {
        let dragRect = CGRect(x: 10, y: 20, width: 50, height: 60)
        let selection = try #require(OverlaySelection.resolve(
            dragRect: dragRect,
            isDragging: true,
            highlightedRect: CGRect(x: 0, y: 0, width: 500, height: 500),
            highlightedWindowID: 42,
            screenHeight: screenHeight
        ))
        #expect(selection.windowID == nil)
        #expect(selection.localRect == dragRect)
        #expect(selection.rect == CGRect(x: 10, y: 920, width: 50, height: 60))
    }

    @Test func tinyDragFallsBackToTheHighlightedWindow() {
        let selection = OverlaySelection.resolve(
            dragRect: CGRect(x: 10, y: 20, width: 3, height: 3),
            isDragging: true,
            highlightedRect: CGRect(x: 0, y: 0, width: 500, height: 500),
            highlightedWindowID: 7,
            screenHeight: screenHeight
        )
        #expect(selection?.windowID == 7)
    }

    @Test func clickWithoutAHighlightedWindowSelectsNothing() {
        let selection = OverlaySelection.resolve(
            dragRect: .zero,
            isDragging: false,
            highlightedRect: nil,
            highlightedWindowID: nil,
            screenHeight: screenHeight
        )
        #expect(selection == nil)
    }

    @Test func captureSelectionDefaultsToARegion() {
        let region = CaptureSelection(rect: CGRect(x: 0, y: 0, width: 10, height: 10), displayID: 1, scaleFactor: 2)
        #expect(region.windowID == nil)
        let window = CaptureSelection(rect: .zero, displayID: 1, scaleFactor: 2, windowID: 5)
        #expect(window.windowID == 5)
    }
}

@MainActor
struct WindowCaptureSettingsTests {
    @Test func includeShadowDefaultsToOffAndPersists() {
        let settings = AppSettings.shared
        let suite = UserDefaults(suiteName: AppSettings.testDefaultsSuiteName)
        let original = settings.windowCaptureIncludesShadow
        defer { settings.windowCaptureIncludesShadow = original }

        #expect(original == false)
        settings.windowCaptureIncludesShadow = true
        #expect(suite?.object(forKey: "windowCaptureIncludesShadow") as? Bool == true)
    }

    @Test func shadowCanvasAddsRoomOnEverySide() {
        let frame = CGSize(width: 800, height: 528)
        #expect(WindowCapture.canvasPointSize(frameSize: frame, includeShadow: false) == frame)
        let canvas = WindowCapture.canvasPointSize(frameSize: frame, includeShadow: true)
        #expect(canvas.width == 800 + WindowCapture.shadowMargin * 2)
        #expect(canvas.height == 528 + WindowCapture.shadowMargin * 2)
    }

    @Test func croppingKeepsExactlyTheDrawnPixels() throws {
        // 100x80 canvas; content (including a faint shadow pixel) spans x 10...59, y 5...44 from the top.
        let context = try #require(CGContext(
            data: nil, width: 100, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        // CGContext's origin is bottom-left: top-left y 5...44 is bottom-left y 35...74.
        context.fill(CGRect(x: 10, y: 36, width: 49, height: 39))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.05))
        context.fill(CGRect(x: 59, y: 35, width: 1, height: 1))
        let image = try #require(context.makeImage())

        #expect(WindowCapture.visibleBounds(of: image) == CGRect(x: 10, y: 5, width: 50, height: 40))
        let cropped = try #require(WindowCapture.croppedToVisibleContent(image))
        #expect(cropped.width == 50)
        #expect(cropped.height == 40)
    }

    @Test func fullyTransparentImagesAreNotCropped() throws {
        let context = try #require(CGContext(
            data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let image = try #require(context.makeImage())
        #expect(WindowCapture.visibleBounds(of: image) == nil)
    }

    @Test func recordingStreamsAreSRGB() {
        let config = RecordingManager.makeStreamConfiguration(
            sourceRect: CGRect(x: 0, y: 0, width: 100, height: 100), width: 200, height: 200, showsMouseClicks: false
        )
        #expect(config.colorSpaceName == CGColorSpace.sRGB)
    }
}

struct CaptureSelectionSnappingTests {
    @Test func fractionalSelectionsSnapToThePixelGrid() {
        // The selection from the bug report: 756.795 x 315.95 pt at (185.535, 308.507), 2x.
        let selection = CaptureSelection(
            rect: CGRect(x: 185.53543, y: 308.50726, width: 756.79525, height: 315.95251),
            displayID: 1,
            scaleFactor: 2
        )
        #expect(selection.rect == CGRect(x: 185.5, y: 308.5, width: 757, height: 316))
        #expect(selection.pixelWidth == 1514)
        #expect(selection.pixelHeight == 632)
        #expect(CGFloat(selection.pixelWidth) == selection.rect.width * 2)
    }

    @Test func wholePointSelectionsAreUnchanged() {
        let rect = CGRect(x: 320, y: 212, width: 800, height: 500)
        #expect(CaptureSelection(rect: rect, displayID: 1, scaleFactor: 2).rect == rect)
        #expect(CaptureSelection(rect: rect, displayID: 1, scaleFactor: 1).rect == rect)
    }

    @Test func halfPointSelectionsKeepTheirOddPixelSize() {
        let selection = CaptureSelection(rect: CGRect(x: 10, y: 10, width: 100.5, height: 50.5), displayID: 1, scaleFactor: 2)
        #expect(selection.pixelWidth == 201)
        #expect(selection.pixelHeight == 101)
    }

    @Test func tinySelectionsKeepAtLeastOnePixel() {
        let selection = CaptureSelection(rect: CGRect(x: 10.1, y: 10.1, width: 0.1, height: 0.1), displayID: 1, scaleFactor: 2)
        #expect(selection.pixelWidth == 1)
        #expect(selection.pixelHeight == 1)
    }
}
