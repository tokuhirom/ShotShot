import Foundation
import Testing
@testable import ShotShot

struct ScrollPageTrackerTests {
    private typealias Page = ScrollTestPage

    /// Scrolls `page` through `offsets` and returns the tracker.
    private static func track(_ page: Page, _ offsets: [Int], on screen: Page.Screen = Page.Screen()) -> ScrollPageTracker {
        let tracker = ScrollPageTracker()
        for (time, offset) in offsets.enumerated() {
            tracker.add(page.frame(at: offset, on: screen, time: time))
        }
        return tracker
    }

    /// The first row where the image differs from the page (in `columns`), or nil if it shows
    /// exactly the first `height` rows.
    private static func firstWrongRow(_ image: ScrollPageImage, _ page: Page, height: Int, columns: Range<Int>? = nil) -> Int? {
        let columns = columns ?? 0..<page.width
        for row in 0..<max(image.height, height) {
            guard row < image.height, row < height else { return row }
            let range = ((row * page.width + columns.lowerBound) * 4)..<((row * page.width + columns.upperBound) * 4)
            guard image.pixels[range].elementsEqual(page.pixels[range]) else { return row }
        }
        return nil
    }

    // MARK: - Scrolling at different speeds

    @Test func slowScrollLosesNoRows() throws {
        // 8% of the height per frame: the original (since removed) scroll capture dropped such frames.
        let page = Page.article(height: 2000)
        let tracker = Self.track(page, Array(stride(from: 0, through: 1480, by: 40)))
        let image = try #require(tracker.finish())
        #expect(!tracker.progress.isLastFrameMissing)
        #expect(Self.firstWrongRow(image, page, height: 1980) == nil)
    }

    @Test func singlePixelStepsLoseNoRows() throws {
        let page = Page.article(height: 600)
        let image = try #require(Self.track(page, Array(0...70)).finish())
        #expect(Self.firstWrongRow(image, page, height: 570) == nil)
    }

    @Test func deceleratingFlicksLoseNoRows() throws {
        let page = Page.article(height: 3600)
        var offsets = [0]
        for _ in 0..<3 {
            var step = 280
            while step > 0 {
                offsets.append(offsets.last! + step)
                step = step * 7 / 10
            }
        }
        let end = try #require(offsets.last)
        let image = try #require(Self.track(page, offsets).finish())
        #expect(Self.firstWrongRow(image, page, height: end + 500) == nil)
    }

    @Test func smallLastStepIsIncluded() throws {
        let page = Page.article(height: 1200)
        let image = try #require(Self.track(page, [0, 100, 200, 300, 307]).finish())
        #expect(Self.firstWrongRow(image, page, height: 807) == nil)
    }

    @Test func scrollingBackAddsNothingTwice() throws {
        let page = Page.article(height: 2000)
        let down = Array(stride(from: 0, through: 600, by: 60))
        let back = Array(stride(from: 540, through: 150, by: -65))
        let again = Array(stride(from: 170, through: 1100, by: 62))
        let image = try #require(Self.track(page, down + back + again).finish())
        #expect(Self.firstWrongRow(image, page, height: again.last! + 500) == nil)

        // Finishing further up keeps everything that was seen.
        let stopped = try #require(Self.track(page, down + back).finish())
        #expect(Self.firstWrongRow(stopped, page, height: 1100) == nil)
    }

    // MARK: - Losing the position

    @Test func framesWithoutOverlapAreNotJoined() throws {
        let page = Page.article(height: 4000)
        let tracker = Self.track(page, [0, 60, 120])
        for offset in stride(from: 1500, through: 1800, by: 100) {
            tracker.add(page.frame(at: offset))
            #expect(tracker.progress.isLastFrameMissing)
        }
        #expect(tracker.progress.isLost)
        let image = try #require(tracker.finish())
        #expect(Self.firstWrongRow(image, page, height: 620) == nil)
    }

    @Test func scrollingBackAfterLosingThePositionResumes() throws {
        let page = Page.article(height: 4000)
        let tracker = Self.track(page, [0, 60, 120, 1500, 1600, 1700, 1800, 1200, 700])
        #expect(tracker.progress.isLost)
        tracker.add(page.frame(at: 300))
        #expect(!tracker.progress.isLost)
        #expect(!tracker.progress.isLastFrameMissing)
        for offset in stride(from: 380, through: 1100, by: 80) {
            tracker.add(page.frame(at: offset))
        }
        let image = try #require(tracker.finish())
        #expect(Self.firstWrongRow(image, page, height: 1600) == nil)
    }

    /// Unrelated parts of a page must never pass for an overlap.
    @Test(arguments: ["article", "table", "sparse"]) func unrelatedFramesNeverMatch(kind: String) throws {
        let page = switch kind {
        case "article": Page.article(height: 6000)
        case "table": Page.table(height: 6000, numbered: true)
        default: Page.sparse(height: 6000)
        }
        let estimator = ScrollShiftEstimator(height: 500, columns: page.frame(at: 0).columns)
        var random = Page.Random(seed: 3)
        for _ in 0..<15 {
            let first = random.next(2400)
            let second = first + 500 + random.next(2500)
            let frames = (page.frame(at: first), page.frame(at: second))
            #expect(estimator.shift(from: frames.0, to: frames.1) == .unknown, "\(first) and \(second)")
            #expect(estimator.shift(from: frames.1, to: frames.0) == .unknown, "\(second) and \(first)")
        }
    }

    // MARK: - Things that do not scroll

    @Test func headerAndFooterAppearOnce() throws {
        let page = Page.article(height: 2000)
        var header = Page(height: 50, background: 225)
        header.randomText(count: 20, x: 12, y: 16)
        var footer = Page(height: 40, background: 210, seed: 8)
        footer.randomText(count: 24, x: 12, y: 12)
        let screen = Page.Screen(header: header, footer: footer)
        let offsets = Array(stride(from: 0, through: 1200, by: 75))

        let image = try #require(Self.track(page, offsets, on: screen).finish())

        #expect(image.height == 1700)
        let rowLength = page.width * 4
        #expect(image.pixels.prefix(header.pixels.count).elementsEqual(header.pixels))
        #expect(image.pixels.suffix(footer.pixels.count).elementsEqual(footer.pixels))
        let middle = (50 * rowLength)..<(1660 * rowLength)
        #expect(image.pixels[middle].elementsEqual(page.pixels[middle]))
    }

    @Test func sidebarDoesNotConfuseThePosition() throws {
        let page = Page.article(height: 2000)
        var sidebar = Page(width: 120, height: 500, background: 240, seed: 4)
        for y in stride(from: 12, to: 480, by: 30) { sidebar.randomText(count: 8, x: 10, y: y) }
        let offsets = Array(stride(from: 0, through: 1200, by: 48))

        let tracker = Self.track(page, offsets, on: Page.Screen(sidebar: sidebar))

        #expect(!tracker.progress.isLastFrameMissing)
        let image = try #require(tracker.finish())
        #expect(Self.firstWrongRow(image, page, height: 1700, columns: 120..<400) == nil)
    }

    @Test func videoInThePageDoesNotConfuseThePosition() throws {
        let page = Page.article(height: 2400)
        let screen = Page.Screen(video: (rows: 600..<900, columns: 30..<250))
        let offsets = Array(stride(from: 0, through: 1500, by: 50))
        let image = try #require(Self.track(page, offsets, on: screen).finish())
        #expect(Self.firstWrongRow(image, page, height: 2000, columns: 252..<400) == nil)
    }

    @Test func videoOnAPageThatStandsStillAddsNothing() throws {
        let page = Page.article(height: 1000)
        let screen = Page.Screen(video: (rows: 150..<350, columns: 30..<300))
        let tracker = Self.track(page, [Int](repeating: 0, count: 8), on: screen)
        #expect(tracker.progress == ScrollPageTracker.Progress(pageHeight: 500))
        #expect(tracker.finish()?.height == 500)
    }

    @Test func bounceAtTheEndIsLeftOut() throws {
        var page = Page.article(height: 1200)
        page.randomText(count: 26, x: 30, y: 1180)  // the page ends right below some text
        let down = Array(stride(from: 0, through: 700, by: 70))
        let image = try #require(Self.track(page, down + [730, 748, 755, 742, 716, 700]).finish())
        #expect(Self.firstWrongRow(image, page, height: 1200) == nil)
    }

    /// Scrolling back up on purpose is not a bounce, even when the page ends with a margin.
    @Test func marginAtTheEndIsKeptWhenScrollingBack() throws {
        var page = Page.article(height: 1200)
        page.fill(x: 0, y: 1100, width: page.width, height: 100, color: [255, 255, 255])
        let down = Array(stride(from: 0, through: 700, by: 70))
        let image = try #require(Self.track(page, down + [600, 500, 400]).finish())
        #expect(Self.firstWrongRow(image, page, height: 1200) == nil)
    }

    // MARK: - Pages with little to go by

    @Test func tableWithSimilarRowsIsPutTogether() throws {
        let page = Page.table(height: 2000, numbered: true)
        // Includes steps close to one and two rows of the table (36 px).
        let steps = [20, 35, 36, 37, 60, 71, 72, 80, 50, 36, 36, 90, 40, 15, 5]
        let offsets = steps.reduce(into: [0]) { $0.append($0.last! + $1) }
        let image = try #require(Self.track(page, offsets).finish())
        #expect(Self.firstWrongRow(image, page, height: offsets.last! + 500) == nil)
    }

    /// With identical rows nobody can tell how far the page moved, so nothing may be added.
    @Test func identicalRowsAreReportedAsLost() throws {
        let page = Page.table(height: 2000, numbered: false)
        let tracker = Self.track(page, [0, 10, 20, 30, 40, 50])
        #expect(tracker.progress.isLost)
        #expect(tracker.finish()?.height == 500)
    }

    @Test func mostlyEmptyPageIsPutTogether() throws {
        let page = Page.sparse(height: 2400)
        let offsets = Array(stride(from: 0, through: 1800, by: 60))
        let image = try #require(Self.track(page, offsets).finish())
        #expect(Self.firstWrongRow(image, page, height: 2300) == nil)
    }

    // MARK: - Edge cases

    @Test func noFrameGivesNoImage() {
        #expect(ScrollPageTracker().finish() == nil)
    }

    @Test func singleFrameIsReturnedAsIs() throws {
        let page = Page.article(height: 600)
        let image = try #require(Self.track(page, [0]).finish())
        #expect(Self.firstWrongRow(image, page, height: 500) == nil)
    }

    @Test func frameOfAnotherSizeIsNotPlaced() {
        let page = Page.article(height: 1000)
        let tracker = Self.track(page, [0, 40])
        tracker.add(page.frame(at: 60, on: Page.Screen(height: 480)))
        #expect(tracker.progress.isLastFrameMissing)
    }
}
