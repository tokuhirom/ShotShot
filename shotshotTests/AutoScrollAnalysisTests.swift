import CoreGraphics
import Testing
@testable import ShotShot

/// Synthetic pages for the auto-scroll analysis: a tall document of noise-like rows, seen
/// through a viewport scrolled to some offset, optionally with a static header and footer.
private struct RGB: Equatable {
    let red: UInt8
    let green: UInt8
    let blue: UInt8

    init(_ red: UInt8, _ green: UInt8, _ blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

private enum Page {
    static let width = 64
    static let scrollbarWidth = 4
    static let scrollbarThumbHeight = 40
    static let edgeGap = 24..<40
    static let edgeColor = RGB(255, 255, 255)

    /// Color of document pixel (x, y). Distinct for every row, so every offset is unambiguous.
    static func documentPixel(x: Int, y: Int, blank: Bool) -> RGB {
        if blank { return RGB(240, 240, 240) }
        var hash = UInt32(truncatingIfNeeded: x &* 73_856_093) ^ UInt32(truncatingIfNeeded: y &* 19_349_663)
        hash = (hash ^ (hash >> 13)) &* 0x5bd1_e995
        hash ^= hash >> 15
        return RGB(UInt8(hash & 0xff), UInt8((hash >> 8) & 0xff), UInt8((hash >> 16) & 0xff))
    }

    /// A viewport of `height` rows showing the document from row `top + header` on, under a
    /// `header`-row band and above a `footer`-row band that never scroll. Viewport row `r` in
    /// the middle shows document row `top + r`.
    /// With `scrollbarThumb`, the rightmost columns show a scrollbar whose thumb starts at that
    /// viewport row (over the bands too, as in a selection that includes the window's edge).
    /// With `edge`, the bottom rows show a white line over the document, which shows through
    /// in a few columns (as a window's bottom edge over a page with vertical lines).
    static func image(
        top: Int, height: Int = 200, header: Int = 0, footer: Int = 0, blank: Bool = false,
        scrollbarThumb: Int? = nil, edge: Int = 0
    ) -> CGImage {
        let bytesPerRow = width * 4
        var bytes = [UInt8](repeating: 255, count: bytesPerRow * height)
        for row in 0..<height {
            for x in 0..<width {
                var rgb: RGB
                if row < header {
                    rgb = RGB(200, 30, UInt8(x * 3))
                } else if row >= height - footer {
                    rgb = RGB(30, 200, UInt8(x * 3))
                } else {
                    rgb = documentPixel(x: x, y: top + row, blank: blank)
                }
                if row >= height - edge, !edgeGap.contains(x) {
                    rgb = edgeColor
                }
                if let thumb = scrollbarThumb, x >= width - scrollbarWidth {
                    rgb = (thumb..<thumb + scrollbarThumbHeight).contains(row) ? RGB(150, 150, 150) : RGB(20, 20, 20)
                }
                let offset = row * bytesPerRow + x * 4
                bytes[offset] = rgb.red
                bytes[offset + 1] = rgb.green
                bytes[offset + 2] = rgb.blue
            }
        }
        let context = CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        return context.makeImage()!
    }

    static func frame(top: Int, height: Int = 200, header: Int = 0, footer: Int = 0, blank: Bool = false) -> AutoScrollFrame {
        AutoScrollFrame(image: image(top: top, height: height, header: header, footer: footer, blank: blank))!
    }

    /// RGB of pixel (x, y) of `image` (top-left origin).
    static func pixel(_ image: CGImage, x: Int, y: Int) -> RGB {
        let bytesPerRow = image.width * 4
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * image.height)
        let context = CGContext(
            data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let offset = y * bytesPerRow + x * 4
        return RGB(bytes[offset], bytes[offset + 1], bytes[offset + 2])
    }
}

struct AutoScrollSettleTests {
    @Test func settlesWhenTwoCapturesMatchAfterMoving() {
        var detector = AutoScrollSettleDetector(baseline: Page.frame(top: 0))
        #expect(detector.add(Page.frame(top: 60), elapsed: 0.1) == .waiting)  // still moving
        #expect(detector.add(Page.frame(top: 120), elapsed: 0.2) == .waiting)
        #expect(detector.add(Page.frame(top: 120), elapsed: 0.3) == .settled)
    }

    @Test func waitsForASlowAppBeforeCallingItUnchanged() {
        var detector = AutoScrollSettleDetector(baseline: Page.frame(top: 0), noMovementWait: 0.6)
        // The app has not reacted yet: the same frames as before the step are no reason to stop.
        #expect(detector.add(Page.frame(top: 0), elapsed: 0.1) == .waiting)
        #expect(detector.add(Page.frame(top: 0), elapsed: 0.3) == .waiting)
        // ...and once it does, the capture is not mistaken for a settled one.
        #expect(detector.add(Page.frame(top: 140), elapsed: 0.4) == .waiting)
        #expect(detector.add(Page.frame(top: 140), elapsed: 0.5) == .settled)
    }

    @Test func reportsUnchangedAfterTheNoMovementWait() {
        var detector = AutoScrollSettleDetector(baseline: Page.frame(top: 0), noMovementWait: 0.6)
        #expect(detector.add(Page.frame(top: 0), elapsed: 0.2) == .waiting)
        #expect(detector.add(Page.frame(top: 0), elapsed: 0.7) == .unchanged)
    }

    @Test func timesOutWhenTheContentNeverStops() {
        var detector = AutoScrollSettleDetector(baseline: Page.frame(top: 0), timeout: 2)
        #expect(detector.add(Page.frame(top: 10), elapsed: 0.5) == .waiting)
        #expect(detector.add(Page.frame(top: 20), elapsed: 1.0) == .waiting)
        #expect(detector.add(Page.frame(top: 30), elapsed: 2.1) == .timedOut)
    }
}

struct AutoScrollOffsetTests {
    @Test func findsTheExpectedStep() {
        let match = AutoScrollOffsetFinder.find(
            previous: Page.frame(top: 0), next: Page.frame(top: 140), bands: AutoScrollBands(), expected: 140
        )
        #expect(match?.offset == 140)
    }

    @Test func findsAStepCloseToTheExpectedOne() {
        // Smooth scrolling or a different scale: a little off the posted step.
        let match = AutoScrollOffsetFinder.find(
            previous: Page.frame(top: 0), next: Page.frame(top: 131), bands: AutoScrollBands(), expected: 140
        )
        #expect(match?.offset == 131)
    }

    @Test func findsAMuchSmallerScroll() {
        // The end of the page: the content moved far less than asked.
        let match = AutoScrollOffsetFinder.find(
            previous: Page.frame(top: 0), next: Page.frame(top: 37), bands: AutoScrollBands(), expected: 140
        )
        #expect(match?.offset == 37)
    }

    @Test func measuresWithinTheStaticBands() {
        let bands = AutoScrollBands(header: 24, footer: 16)
        let match = AutoScrollOffsetFinder.find(
            previous: Page.frame(top: 0, header: 24, footer: 16),
            next: Page.frame(top: 100, header: 24, footer: 16),
            bands: bands,
            expected: 110
        )
        #expect(match?.offset == 100)
    }

    @Test func prefersTheExpectedStepOnABlankPage() {
        // Every offset matches a blank page; the posted step is the best guess.
        let match = AutoScrollOffsetFinder.find(
            previous: Page.frame(top: 0, blank: true), next: Page.frame(top: 140, blank: true),
            bands: AutoScrollBands(), expected: 140
        )
        #expect(match?.offset == 140)
    }

    @Test func findsNothingBetweenUnrelatedFrames() {
        // 1000 rows further down: no overlap at all.
        let match = AutoScrollOffsetFinder.find(
            previous: Page.frame(top: 0), next: Page.frame(top: 1000), bands: AutoScrollBands(), expected: 140
        )
        #expect(match == nil)
    }
}

struct AutoScrollTrackerTests {
    @Test func detectsTheEndOfThePage() {
        var tracker = AutoScrollTracker(expectedStep: 140)
        #expect(tracker.add(Page.frame(top: 0)) == .scrolled(offset: 0))
        #expect(tracker.add(Page.frame(top: 140)) == .scrolled(offset: 140))
        // The last step reaches the end of the document and moves less.
        #expect(tracker.add(Page.frame(top: 200)) == .scrolled(offset: 60))
        // Another step changes nothing.
        #expect(tracker.add(Page.frame(top: 200)) == .unchanged)
        #expect(tracker.offsets == [140, 60])
        #expect(tracker.composedHeight == 400)
    }

    @Test func treatsAChangeWithoutScrollingAsTheEnd() {
        var tracker = AutoScrollTracker(expectedStep: 140)
        tracker.add(Page.frame(top: 0))
        // Only a few rows at the top changed (e.g. an animation); the content did not move.
        let animated = Page.frame(top: 0, header: 2)
        #expect(tracker.add(animated) == .notScrolled)
        #expect(tracker.offsets.isEmpty)
    }

    @Test func findsTheStaticBands() {
        var tracker = AutoScrollTracker(expectedStep: 100)
        tracker.add(Page.frame(top: 0, header: 24, footer: 16))
        tracker.add(Page.frame(top: 100, header: 24, footer: 16))
        tracker.add(Page.frame(top: 200, header: 24, footer: 16))
        #expect(tracker.bands == AutoScrollBands(header: 24, footer: 16))
        #expect(tracker.offsets == [100, 100])
    }

    /// A wide sheet with data in its leftmost columns only (inside the sides the band
    /// comparison leaves out), the rest of every row blank, and optionally a scrollbar thumb
    /// at the bottom right.
    private static func sideSheet(top: Int, thumb: Bool = false) -> AutoScrollFrame {
        let width = 1000, height = 200, dataColumns = 20
        let bytesPerRow = width * 4
        var bytes = [UInt8](repeating: 240, count: bytesPerRow * height)
        for row in 0..<height {
            let gray = Page.documentPixel(x: 0, y: top + row, blank: false).red
            for x in 0..<width {
                var value: UInt8 = 240
                if x < dataColumns { value = gray }
                if thumb, x >= width - 12, row >= height - 40 { value = 120 }
                let offset = row * bytesPerRow + x * 4
                bytes[offset] = value
                bytes[offset + 1] = value
                bytes[offset + 2] = value
            }
        }
        let context = CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        return AutoScrollFrame(image: context.makeImage()!)!
    }

    @Test func measuresScrollsThatChangeOnlyTheSides() {
        var tracker = AutoScrollTracker(expectedStep: 140)
        tracker.add(Self.sideSheet(top: 0))
        #expect(tracker.add(Self.sideSheet(top: 140)) == .scrolled(offset: 140))
        // A short final scroll: much less than the expected step.
        #expect(tracker.add(Self.sideSheet(top: 177)) == .scrolled(offset: 37))
        // The content stays; only a scrollbar thumb appears.
        #expect(tracker.add(Self.sideSheet(top: 177, thumb: true)) == .notScrolled)
        #expect(tracker.add(Self.sideSheet(top: 177)) == .unchanged)
        #expect(tracker.offsets == [140, 37])
        #expect(tracker.composedHeight == 377)
    }

    @Test func findsTheStaticBandsWhenAScrollbarThumbMovesOverThem() {
        // The thumb moves down with every step and finally reaches the footer.
        var tracker = AutoScrollTracker(expectedStep: 100)
        for (top, thumb) in [(0, 0), (100, 80), (200, 160)] {
            tracker.add(AutoScrollFrame(image: Page.image(top: top, header: 24, footer: 16, scrollbarThumb: thumb))!)
        }
        #expect(tracker.bands == AutoScrollBands(header: 24, footer: 16))
        #expect(tracker.offsets == [100, 100])
    }
}

struct AutoScrollComposerTests {
    /// Runs the tracker over viewports scrolled to `tops` and composes them.
    private static func compose(
        tops: [Int], expectedStep: Int, header: Int = 0, footer: Int = 0, edge: Int = 0
    ) -> (CGImage?, AutoScrollTracker) {
        var tracker = AutoScrollTracker(expectedStep: expectedStep)
        var images: [CGImage] = []
        for top in tops {
            let image = Page.image(top: top, header: header, footer: footer, edge: edge)
            switch tracker.add(AutoScrollFrame(image: image)!) {
            case .scrolled, .unverified: images.append(image)
            case .unchanged, .notScrolled: break
            }
        }
        return (AutoScrollComposer.compose(images: images, offsets: tracker.offsets, bands: tracker.bands), tracker)
    }

    /// Checks that row `y` of the result shows document row `y` (rows below the header) in a
    /// few columns.
    private static func expectDocumentRows(_ image: CGImage, from first: Int, to last: Int) {
        for y in stride(from: first, to: last, by: 7) {
            for x in [0, 13, 40, 63] {
                let actual = Page.pixel(image, x: x, y: y)
                let expected = Page.documentPixel(x: x, y: y, blank: false)
                #expect(actual == expected, "row \(y), column \(x)")
                if actual != expected { return }
            }
        }
    }

    @Test func composesEveryRowOnce() throws {
        let (image, _) = Self.compose(tops: [0, 140, 280, 330, 330], expectedStep: 140)
        let composed = try #require(image)
        #expect(composed.height == 330 + 200)
        Self.expectDocumentRows(composed, from: 0, to: composed.height)
    }

    @Test func composesAnAppThatScrollsLessThanAsked() throws {
        // The app scrolls 100 px for every 140 px step.
        let (image, tracker) = Self.compose(tops: [0, 100, 200, 300], expectedStep: 140)
        #expect(tracker.offsets == [100, 100, 100])
        let composed = try #require(image)
        #expect(composed.height == 300 + 200)
        Self.expectDocumentRows(composed, from: 0, to: composed.height)
    }

    @Test func keepsTheStaticBandsOnce() throws {
        let (image, tracker) = Self.compose(tops: [0, 120, 240], expectedStep: 120, header: 24, footer: 16)
        #expect(tracker.bands == AutoScrollBands(header: 24, footer: 16))
        let composed = try #require(image)
        #expect(composed.height == 240 + 200)
        // Header on top, footer at the bottom, the document in between without repeats.
        #expect(Page.pixel(composed, x: 0, y: 0) == RGB(200, 30, 0))
        #expect(Page.pixel(composed, x: 0, y: composed.height - 1) == RGB(30, 200, 0))
        Self.expectDocumentRows(composed, from: 24, to: composed.height - 16)
    }

    @Test func keepsTheWindowsBottomEdgeOnlyAtTheBottom() throws {
        // The edge is drawn over the scrolling document, so it is no static band.
        let (image, tracker) = Self.compose(tops: [0, 120, 240], expectedStep: 120, edge: 3)
        #expect(tracker.bands.footer == 0)
        let composed = try #require(image)
        #expect(composed.height == 240 + 200)
        Self.expectDocumentRows(composed, from: 0, to: composed.height - 3)
        #expect(Page.pixel(composed, x: 0, y: composed.height - 1) == Page.edgeColor)
    }
}
