import CoreGraphics
import Foundation

/// Decides when the screen has settled after ShotShot posted a scroll step.
///
/// Captures are fed in as they are taken, with the time since the step was posted. The screen
/// has settled when two consecutive captures are the same and differ from the frame before
/// the step (the `baseline`). Captures that still equal the baseline may only mean the app has
/// not reacted yet, so they settle only after `noMovementWait`: then the step did not move
/// anything. After `timeout` the latest capture is used whatever it shows (e.g. an animation
/// that never stops).
struct AutoScrollSettleDetector {
    enum Decision: Equatable {
        case waiting
        /// Two consecutive captures matched after the content moved.
        case settled
        /// The content still equals the baseline after `noMovementWait`.
        case unchanged
        /// `timeout` passed; use the latest capture.
        case timedOut
    }

    static let defaultNoMovementWait: TimeInterval = 0.6
    static let defaultTimeout: TimeInterval = 2.0

    let baseline: AutoScrollFrame
    let noMovementWait: TimeInterval
    let timeout: TimeInterval
    private var previous: AutoScrollFrame?

    init(
        baseline: AutoScrollFrame,
        noMovementWait: TimeInterval = defaultNoMovementWait,
        timeout: TimeInterval = defaultTimeout
    ) {
        self.baseline = baseline
        self.noMovementWait = noMovementWait
        self.timeout = timeout
    }

    mutating func add(_ frame: AutoScrollFrame, elapsed: TimeInterval) -> Decision {
        defer { previous = frame }
        if AutoScrollCompare.isSame(frame, baseline) {
            if elapsed >= noMovementWait { return .unchanged }
            return elapsed >= timeout ? .timedOut : .waiting
        }
        if let previous, AutoScrollCompare.isSame(frame, previous) {
            return .settled
        }
        return elapsed >= timeout ? .timedOut : .waiting
    }
}

/// Rows at the top (header) and bottom (footer) of the frames that do not scroll, such as a
/// sticky toolbar or a window's separator line just inside the selection.
struct AutoScrollBands: Equatable, Sendable {
    var header = 0
    var footer = 0
}

/// Finds how far the content moved between two frames, given the expected step.
enum AutoScrollOffsetFinder {
    struct Match: Equatable {
        /// Rows the content moved up (0: it did not move).
        let offset: Int
        /// Mean absolute difference of the overlapping rows at that offset (0...255).
        let difference: Float
    }

    /// An offset matches when the overlapping rows differ by at most this on average.
    static let matchThreshold: Float = 4
    /// Offsets whose difference is within this of the best one count as equally good; the one
    /// closest to the expected step wins (e.g. on a blank page every offset matches).
    static let tieMargin: Float = 0.25

    /// The offset at which the scrolling middle of `next` (without the `bands`) continues
    /// `previous`, or nil if no offset matches.
    ///
    /// Offsets within a narrow window around `expected` are tried first; the step ShotShot
    /// posted is usually what the app scrolled. Only when none of them matches are all
    /// offsets tried, for apps that scroll by a different amount (smooth scrolling, a
    /// different scale) and for the end of the page, where the content moves less.
    ///
    /// With `exhaustive`, all offsets (0 included) are tried at once and the best one wins.
    /// For frames that differ only at their sides: most of each row is then the same blank
    /// background, so even a wrong offset differs little on average and may pass the
    /// threshold in the narrow window.
    static func find(
        previous: AutoScrollFrame, next: AutoScrollFrame, bands: AutoScrollBands, expected: Int, exhaustive: Bool = false
    ) -> Match? {
        guard previous.height == next.height, previous.rowLength == next.rowLength else { return nil }
        let middle = next.height - bands.header - bands.footer
        let minOverlap = max(8, middle / 10)
        let maxOffset = middle - minOverlap
        guard maxOffset >= 1 else { return nil }

        let target = min(max(expected, 1), maxOffset)
        let window = max(8, target / 8)
        let narrow = Array(max(1, target - window)...min(maxOffset, target + window))
        if !exhaustive,
           let match = best(of: narrow, previous: previous, next: next, bands: bands, middle: middle, expected: target),
           match.difference <= matchThreshold {
            return match
        }
        guard let match = best(of: Array(0...maxOffset), previous: previous, next: next, bands: bands, middle: middle, expected: target),
              match.difference <= matchThreshold else {
            return nil
        }
        return match
    }

    private static func best(
        of offsets: [Int], previous: AutoScrollFrame, next: AutoScrollFrame, bands: AutoScrollBands, middle: Int, expected: Int
    ) -> Match? {
        let scored = offsets.map { offset in
            Match(
                offset: offset,
                difference: AutoScrollCompare.meanDifference(
                    previous, from: bands.header + offset, next, from: bands.header, rows: middle - offset
                )
            )
        }
        guard let lowest = scored.map(\.difference).min() else { return nil }
        return scored
            .filter { $0.difference <= lowest + tieMargin }
            .min { abs($0.offset - expected) < abs($1.offset - expected) }
    }
}

/// Follows an auto-scroll capture frame by frame: the static bands, how far each kept frame
/// scrolled, and when the end of the page is reached.
///
/// The bands are the smallest numbers of matching rows at the top and bottom over the pairs of
/// frames seen so far, so they only shrink. An offset found with
/// larger bands is still right: they only left more rows out of the comparison.
struct AutoScrollTracker {
    enum Outcome: Equatable {
        /// The content moved up by `offset` rows; the frame is kept.
        case scrolled(offset: Int)
        /// No offset matched; the frame is kept, assuming the expected step.
        case unverified(offset: Int)
        /// The frame is the same as the previous one: the end of the page.
        case unchanged
        /// The frame changed, but the content did not move (e.g. an animation at the end of
        /// the page). Treated as the end of the page.
        case notScrolled
    }

    /// Each band is at most this fraction of the frame height.
    static let maxBandFraction = 0.4

    /// The step ShotShot asks the app to scroll, in pixels.
    let expectedStep: Int
    private(set) var frames: [AutoScrollFrame] = []
    /// How far each kept frame after the first scrolled, in pixels.
    private(set) var offsets: [Int] = []
    private var header = Int.max
    private var footer = Int.max

    init(expectedStep: Int) {
        self.expectedStep = expectedStep
    }

    /// The static bands found so far; none until a pair of frames differs.
    var bands: AutoScrollBands {
        guard header != Int.max else { return AutoScrollBands() }
        return AutoScrollBands(header: header, footer: footer)
    }

    /// Height in pixels of the image composed from the kept frames.
    var composedHeight: Int {
        guard let first = frames.first else { return 0 }
        return first.height + offsets.reduce(0, +)
    }

    /// Adds the next frame. The first frame is always kept (as `.scrolled(offset: 0)`).
    @discardableResult
    mutating func add(_ frame: AutoScrollFrame) -> Outcome {
        guard let previous = frames.last else {
            frames.append(frame)
            return .scrolled(offset: 0)
        }
        guard previous.height == frame.height, previous.rowLength == frame.rowLength else {
            return .notScrolled
        }
        // The band comparison leaves the sides of the rows out, so it sees no change when only
        // the sides changed (e.g. a wide sheet with data in its first column only). That is not
        // the end of the page: only a frame that is the same as a whole is. Such a pair says
        // nothing about the bands, and its offset is searched exhaustively (see
        // `AutoScrollOffsetFinder.find`).
        let leading = AutoScrollCompare.leadingMatchingRows(previous, frame)
        if let leading {
            let cap = Int(Double(frame.height) * Self.maxBandFraction)
            header = min(header, leading, cap)
            footer = min(footer, AutoScrollCompare.trailingMatchingRows(previous, frame), cap)
        } else if AutoScrollCompare.isSame(previous, frame) {
            return .unchanged
        }

        let bands = self.bands
        let outcome: Outcome
        if let match = AutoScrollOffsetFinder.find(
            previous: previous, next: frame, bands: bands, expected: expectedStep, exhaustive: leading == nil
        ) {
            guard match.offset > 0 else { return .notScrolled }
            outcome = .scrolled(offset: match.offset)
        } else {
            let middle = frame.height - bands.header - bands.footer
            outcome = .unverified(offset: max(1, min(expectedStep, middle)))
        }
        switch outcome {
        case .scrolled(let offset), .unverified(let offset):
            frames.append(frame)
            offsets.append(offset)
        case .unchanged, .notScrolled:
            break
        }
        return outcome
    }
}

/// Composes the kept frames of an auto-scroll capture into one tall image.
enum AutoScrollComposer {
    /// Rows `top..<top + height` (from the top) of a frame, as a part of the result.
    private struct Piece {
        let image: CGImage
        let top: Int
        let height: Int
    }

    /// Rows at the bottom of the scrolling middle that only the last frame contributes, when
    /// the offsets leave room for them, as a fraction of the frame height. A selection that
    /// includes the window's bottom edge has the edge there, drawn over the scrolling content
    /// (so it is no static band), with the rounded corners and the end of the scrollbar; the
    /// other frames are joined above it, with rows they also show.
    static let bottomTrimFraction = 0.05

    /// The header and every scrolling row once: the first frame down to `trim` rows above the
    /// footer, the rows each later frame newly reveals (`offsets[i - 1]` rows for frame `i`),
    /// taken `trim` rows higher up, and the last frame from there to its bottom, footer included.
    static func compose(images: [CGImage], offsets: [Int], bands: AutoScrollBands) -> CGImage? {
        guard let first = images.first, offsets.count == images.count - 1 else { return nil }
        let width = first.width
        let height = first.height
        guard images.allSatisfy({ $0.width == width && $0.height == height }) else { return nil }
        let footer = min(max(0, bands.footer), height)
        let middle = height - bands.header - footer
        let steps = offsets.map { min(max(0, $0), middle) }
        let trim = max(0, min(Int(Double(height) * bottomTrimFraction), middle - (steps.max() ?? 0)))
        let end = height - footer - trim

        var pieces = [Piece(image: first, top: 0, height: images.count == 1 ? height : end)]
        for (index, (image, rows)) in zip(images.dropFirst(), steps).enumerated() {
            let isLast = index == steps.count - 1
            guard rows > 0 || isLast else { continue }
            pieces.append(Piece(image: image, top: end - rows, height: isLast ? rows + trim + footer : rows))
        }

        let totalHeight = pieces.reduce(0) { $0 + $1.height }
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard totalHeight > 0, let context = CGContext(
            data: nil,
            width: width,
            height: totalHeight,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace(of: first),
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        // CGImage rows count from the top, CGContext rows from the bottom.
        var outputTop = 0
        for piece in pieces {
            if let cropped = piece.image.cropping(to: CGRect(x: 0, y: piece.top, width: width, height: piece.height)) {
                context.draw(cropped, in: CGRect(x: 0, y: totalHeight - outputTop - piece.height, width: width, height: piece.height))
            }
            outputTop += piece.height
        }
        return context.makeImage()
    }

    /// The frames' color space when the bitmap context supports it (captures are sRGB).
    private static func colorSpace(of image: CGImage) -> CGColorSpace {
        if let space = image.colorSpace, space.model == .rgb {
            return space
        }
        return CGColorSpaceCreateDeviceRGB()
    }
}
