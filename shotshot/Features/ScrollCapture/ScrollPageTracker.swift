import Accelerate
import Foundation

/// The stitched page: BGRA pixels, top row first, without padding between the rows.
struct ScrollPageImage: Sendable {
    let width: Int
    let height: Int
    let pixels: Data
}

/// Follows the position of the captured region on the page, frame by frame, and collects the
/// page's rows as they are revealed.
///
/// The position is always measured from a frame that was placed before, never from one that
/// could not be placed, so nothing is lost by scrolling slowly, and after losing track the
/// user can scroll back until the page is recognized again. Scrolling back never adds rows
/// twice: rows are added only below the ones already taken.
///
/// New rows are not taken when they first appear at the bottom edge, but once they are well
/// inside the region. By then lazily loaded content had a moment to appear, and whatever
/// floats at the edges (a footer that could not be told from the page, a button) is not in
/// them. Whatever is left is taken from the frame that got furthest down, at the end.
///
/// Not thread-safe; feed it frames in the order they were captured.
final class ScrollPageTracker {
    struct Progress: Equatable, Sendable {
        /// Height of the page captured so far, in pixels.
        var pageHeight = 0
        /// The last few frames could not be placed: the page moved too far, or it looks the
        /// same in several places. Scrolling back to a part already captured resumes.
        var isLost = false
        /// The very last frame could not be placed.
        var isLastFrameMissing = false
    }

    private struct PlacedFrame {
        let frame: ScrollFrame
        /// Position of the frame's first row on the page; the first frame is at 0.
        let position: Int
    }

    /// A frame or two without a match are common in a fast scroll and mean nothing.
    private static let framesUntilLost = 4

    private(set) var progress = Progress()

    private var estimator: ScrollShiftEstimator?
    /// The frame new ones are compared with. Replaced only after a clear movement, so that a
    /// slow scroll is one measurement and not a sum of many.
    private var anchor: PlacedFrame?
    /// The last frame that was placed.
    private var latest: PlacedFrame?
    /// The frame that got furthest down the page.
    private var deepest: PlacedFrame?
    /// Rows that never scrolled: the smallest counts seen over all movements.
    private var header = Int.max
    private var footer = Int.max
    /// Finished parts of the page, and the page row where they end.
    private var parts: [Data] = []
    private var finishedRows = 0
    private var unplacedFrames = 0

    /// Places the next frame on the page.
    @discardableResult
    func add(_ frame: ScrollFrame) -> Progress {
        guard let anchor, let latest, let estimator else {
            start(with: frame)
            return progress
        }
        var reference = anchor
        var shift = estimator.shift(from: anchor.frame, to: frame)
        if shift == .unknown, latest.position != anchor.position {
            // The last placed frame may be a little closer.
            reference = latest
            shift = estimator.shift(from: latest.frame, to: frame)
        }

        switch shift {
        case .unknown:
            unplacedFrames += 1
            progress.isLastFrameMissing = true
            progress.isLost = unplacedFrames >= Self.framesUntilLost
        case .unmoved:
            place(PlacedFrame(frame: frame, position: reference.position))
        case let .moved(rows, header, footer):
            self.header = min(self.header, header)
            self.footer = min(self.footer, footer)
            place(PlacedFrame(frame: frame, position: reference.position + rows))
        }
        return progress
    }

    private func start(with frame: ScrollFrame) {
        let first = PlacedFrame(frame: frame, position: 0)
        estimator = ScrollShiftEstimator(height: frame.height, columns: frame.columns)
        anchor = first
        latest = first
        deepest = first
        progress.pageHeight = frame.height
    }

    private func place(_ placed: PlacedFrame) {
        guard let anchor, let deepest else { return }
        unplacedFrames = 0
        progress.isLost = false
        progress.isLastFrameMissing = false
        latest = placed
        guard header != Int.max else { return }  // nothing has moved yet

        let movingRows = placed.frame.height - header - footer
        if abs(placed.position - anchor.position) >= max(1, movingRows / 10) {
            self.anchor = placed
        }
        guard placed.position > deepest.position else { return }

        // Rows count as settled once they are a quarter of the way up.
        let settled = placed.frame.height - footer - movingRows / 4
        // The top of the page, with the header, comes from the first frame. After that, only
        // rows that this frame no longer shows (in a fast scroll) come from the previous one.
        finishRows(upTo: max(placed.position + header, finishedRows == 0 ? settled : 0), from: deepest)
        // Take a good strip at a time, so that there are few seams.
        if placed.position + settled - finishedRows >= movingRows / 4 {
            finishRows(upTo: placed.position + settled, from: placed)
        }
        self.deepest = placed
        progress.pageHeight = placed.position + placed.frame.height
    }

    /// Adds the page rows from `finishedRows` up to `end` as `source` shows them.
    private func finishRows(upTo end: Int, from source: PlacedFrame) {
        guard end > finishedRows else { return }
        appendRows((finishedRows - source.position)..<(end - source.position), of: source.frame)
        finishedRows = end
    }

    private func appendRows(_ rows: Range<Int>, of frame: ScrollFrame) {
        let rows = rows.clamped(to: 0..<frame.height)
        guard !rows.isEmpty else { return }
        parts.append(Data(
            bytes: frame.pixels + rows.lowerBound * frame.bytesPerRow,
            count: rows.count * frame.bytesPerRow
        ))
    }

    /// Puts the page together. Returns nil if there was no frame.
    func finish() -> ScrollPageImage? {
        guard let deepest, let latest else { return nil }
        let frame = deepest.frame
        let start = finishedRows - deepest.position
        let footer = self.footer == Int.max ? 0 : self.footer
        let middleEnd = frame.height - footer

        // At the end of a page the content bounces: it moves on for a moment, over an empty
        // area, and returns. Leave that area out.
        let bounce = deepest.position - latest.position
        let restingEnd = max(middleEnd - bounce, start)
        if bounce > 0, bounce < middleEnd / 3, restingEnd < middleEnd, Self.isFeatureless(frame, rows: restingEnd..<middleEnd) {
            appendRows(start..<restingEnd, of: frame)
            appendRows(middleEnd..<frame.height, of: frame)
        } else {
            appendRows(start..<frame.height, of: frame)
        }

        var pixels = Data(capacity: parts.reduce(0) { $0 + $1.count })
        for index in parts.indices {
            pixels.append(parts[index])
            parts[index] = Data()  // free it: a long page takes hundreds of megabytes
        }
        parts = []
        return ScrollPageImage(width: frame.width, height: pixels.count / frame.bytesPerRow, pixels: pixels)
    }

    /// Whether all of `rows` look the same.
    private static func isFeatureless(_ frame: ScrollFrame, rows: Range<Int>) -> Bool {
        guard rows.count > 1 else { return true }
        let count = (rows.count - 1) * frame.columns
        let first = frame.luminance + rows.lowerBound * frame.columns
        let differences = UnsafeMutablePointer<Float>.allocate(capacity: count)
        defer { differences.deallocate() }
        vDSP_vsub(first, 1, first + frame.columns, 1, differences, 1, vDSP_Length(count))
        var largest: Float = 0
        vDSP_maxmgv(differences, 1, &largest, vDSP_Length(count))
        return largest <= ScrollFrame.tolerance / 4
    }
}
