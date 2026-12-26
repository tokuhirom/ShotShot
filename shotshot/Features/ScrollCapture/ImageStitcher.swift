import AppKit
import Accelerate
import Foundation

/// Stitches multiple images vertically by detecting overlapping regions
final class ImageStitcher {

    /// Candidates whose coarse estimate is within this margin of the best estimate are
    /// scored exactly (at most `maxExactCandidates` of them, best estimates first).
    private static let coarseMargin: Float = 0.05
    private static let minExactCandidates = 4
    private static let maxExactCandidates = 16

    /// Stitches an array of images vertically, detecting and removing overlapping regions.
    ///
    /// Rows at the top and bottom of the frames that do not scroll (a sticky header or
    /// footer, or a window's separator line just inside the captured region) are detected
    /// (see `StaticBandTracker`). They are left out of the overlap search and appear once in
    /// the result: the header from the first frame and the footer from the last. The
    /// scrolling rows in between are stitched, and each frame after the first contributes
    /// only the rows it newly reveals, so a frame never draws over rows already taken from
    /// an earlier one.
    /// - Parameter images: Array of CGImages to stitch (in order from top to bottom)
    /// - Returns: A single stitched CGImage
    nonisolated func stitch(images: [CGImage]) -> CGImage? {
        guard !images.isEmpty else { return nil }
        guard images.count > 1 else { return images.first }

        NSLog("[ImageStitcher] Starting to stitch %d images", images.count)

        // Rows each frame newly reveals below the previous one (the scroll distance). Each
        // image's pixels are read once and reused for both pairs it belongs to.
        //
        // The bands are refined pair by pair and only ever shrink. A pair is matched with the
        // bands known so far, which may still be larger than the final ones; that only leaves
        // more rows out of the comparison and does not change the scroll distance. Since the
        // distance fits in the middle used for the pair, it also fits in the final, larger one.
        var tracker = StaticBandTracker(images: images)
        var newRows: [Int] = []
        var previous = SampledImage(image: images[0])
        for i in 1..<images.count {
            let next = SampledImage(image: images[i])
            tracker.update(top: previous, bottom: next)
            let bands = tracker.bands
            let middle = images[i].height - bands.header - bands.footer
            let overlap = findOverlap(top: previous, bottom: next, bands: bands)
            newRows.append(max(0, middle - overlap))
            NSLog("[ImageStitcher] Overlap between image %d and %d: %d pixels", i - 1, i, overlap)
            previous = next
        }
        let bands = tracker.bands
        NSLog("[ImageStitcher] Static bands: header %d px, footer %d px", bands.header, bands.footer)

        // Pieces of the result from top to bottom.
        var pieces: [Piece] = []
        pieces.append(Piece(image: images[0], top: 0, height: images[0].height - bands.footer))
        for i in 1..<images.count {
            guard newRows[i - 1] > 0 else {
                NSLog("[ImageStitcher] Skipping duplicate image %d", i)
                continue
            }
            let middleBottom = images[i].height - bands.footer
            pieces.append(Piece(image: images[i], top: middleBottom - newRows[i - 1], height: newRows[i - 1]))
        }
        if bands.footer > 0, let last = images.last {
            pieces.append(Piece(image: last, top: last.height - bands.footer, height: bands.footer))
        }

        let width = images[0].width
        let totalHeight = pieces.reduce(0) { $0 + $1.height }
        NSLog("[ImageStitcher] Final image size: %dx%d", width, totalHeight)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard totalHeight > 0, let context = CGContext(
            data: nil,
            width: width,
            height: totalHeight,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            NSLog("[ImageStitcher] Failed to create CGContext")
            return nil
        }

        // CGImage rows count from the top, CGContext rows from the bottom.
        var outputTop = 0
        for piece in pieces {
            let cropRect = CGRect(x: 0, y: piece.top, width: piece.image.width, height: piece.height)
            if let cropped = piece.image.cropping(to: cropRect) {
                let rect = CGRect(x: 0, y: totalHeight - outputTop - piece.height, width: cropped.width, height: piece.height)
                context.draw(cropped, in: rect)
            } else {
                NSLog("[ImageStitcher] Failed to crop an image")
            }
            outputTop += piece.height
        }

        NSLog("[ImageStitcher] Stitching complete")
        return context.makeImage()
    }

    /// Finds the overlap between two consecutive images
    ///
    /// Scoring: the similarity of an overlap of `n` rows is the fraction of sampled pixels
    /// (every 2nd row, every 4th column) in the bottom `n` rows of the top image that match
    /// the top `n` rows of the bottom image. Every overlap is a candidate; the most similar
    /// one wins, the largest overlap among ties.
    ///
    /// Overlaps whose rows in the bottom image are all the same as its first row (e.g. a
    /// blank margin) match at any shift, so they are skipped while there are candidates
    /// with content. Otherwise a small blank overlap scores 100% and beats the real one.
    ///
    /// To keep this fast, every candidate's similarity is first estimated from a sparse
    /// subset of its samples, and only the most promising candidates are scored exactly.
    /// All pixel work runs through vDSP, which is optimized in Debug builds too.
    ///
    /// Only the scrolling middle of the frames (without the static `bands`) is compared, and
    /// the overlap is measured in it. A duplicate returns the middle's full height.
    private func findOverlap(top: SampledImage?, bottom: SampledImage?, bands: StaticBands) -> Int {
        guard let top, let bottom else {
            NSLog("[ImageStitcher] Failed to get pixel data")
            return 0
        }
        guard top.columns == bottom.columns else {
            NSLog("[ImageStitcher] Image widths differ, not overlapping")
            return 0
        }

        let scorer = SimilarityScorer(top: top, bottom: bottom, bands: bands)
        let middleHeight = min(scorer.topHeight, scorer.bottomHeight)

        // Search up to one row less than the full height so that tiny scrolls (overlaps
        // above 90%) are found and treated as duplicates below.
        let maxSearchRange = middleHeight - 1
        let minOverlap = 10
        let matchThreshold: Float = 0.65  // Lower threshold to catch more overlaps

        guard maxSearchRange >= minOverlap else { return 0 }

        // Candidates from the largest overlap down, so that ties go to the larger overlap.
        let blankRows = scorer.leadingBlankRowsOfBottom()
        var candidates = Array(stride(from: maxSearchRange, through: max(minOverlap, blankRows + 1), by: -1))
        if candidates.isEmpty {
            candidates = Array(stride(from: maxSearchRange, through: minOverlap, by: -1))
        }

        // Coarse pass: estimate every candidate.
        let estimates = candidates.map { scorer.similarity(overlap: $0, coarse: true) }

        // Exact pass over the most promising candidates.
        let ranked = candidates.indices.sorted { estimates[$0] > estimates[$1] || (estimates[$0] == estimates[$1] && $0 < $1) }
        let bestEstimate = estimates[ranked[0]]
        var exact: [Int: Float] = [:]
        for (rank, index) in ranked.enumerated() {
            guard rank < Self.maxExactCandidates else { break }
            if rank >= Self.minExactCandidates && estimates[index] < bestEstimate - Self.coarseMargin { break }
            exact[candidates[index]] = scorer.similarity(overlap: candidates[index], coarse: false)
        }

        var bestOverlap = 0
        var bestSimilarity: Float = 0
        for overlap in candidates {
            guard let similarity = exact[overlap], similarity > bestSimilarity else { continue }
            bestSimilarity = similarity
            bestOverlap = overlap
        }
        if bestSimilarity <= matchThreshold {
            bestOverlap = 0
        }

        // If the frames match at least as well without any shift as at the best overlap,
        // nothing scrolled: treat the bottom image as a duplicate. Comparing against the best
        // overlap keeps a genuine scroll of a mostly uniform page (which also looks similar
        // without a shift) from being dropped.
        let unshiftedSimilarity = scorer.unshiftedSimilarity()
        if unshiftedSimilarity > 0.90 && unshiftedSimilarity >= bestSimilarity {
            NSLog("[ImageStitcher] Images are %.1f%% similar without a shift, treating as duplicate", unshiftedSimilarity * 100)
            return scorer.bottomHeight
        }

        // If we found high overlap (>90% of height) with decent similarity, treat as full duplicate
        let heightThreshold = middleHeight * 9 / 10
        if bestOverlap >= heightThreshold && bestSimilarity > 0.70 {
            NSLog("[ImageStitcher] High overlap detected (%.2f%% at %d px), treating as duplicate", bestSimilarity * 100, bestOverlap)
            return scorer.bottomHeight
        }

        NSLog("[ImageStitcher] Best similarity: %.2f%% at overlap %d", bestSimilarity * 100, bestOverlap)
        return bestOverlap
    }
}

/// Rows `top..<top + height` (counted from the top) of an image, as a part of the result.
private struct Piece {
    let image: CGImage
    let top: Int
    let height: Int
}

/// Rows at the top and bottom of every frame that do not scroll.
private struct StaticBands {
    var header = 0
    var footer = 0
}

/// Finds the rows at the top (header) and bottom (footer) of the frames that stay the same
/// while the rest scrolls.
///
/// For every pair of consecutive frames that differ at all, the rows at the top that match
/// row for row (see `SimilarityScorer.leadingMatchingRows`) are counted, and likewise at the
/// bottom. The header and footer are the smallest counts over the pairs seen so far, so a
/// single pair in which the edge rows did change (scrolled content) rules them out. Pairs
/// with no difference at all (nothing scrolled) say nothing and are ignored. Each band is
/// capped at `maxFraction` of the height, so most of the frame is always matched.
///
/// Frames of different sizes have no bands.
private struct StaticBandTracker {
    static let maxFraction = 0.4

    private let enabled: Bool
    private let cap: Int
    private var header = Int.max
    private var footer = Int.max

    init(images: [CGImage]) {
        let first = images[0]
        enabled = images.allSatisfy { $0.width == first.width && $0.height == first.height }
        cap = Int(Double(first.height) * Self.maxFraction)
    }

    /// The bands found so far; none until a pair of frames differs.
    var bands: StaticBands {
        guard enabled, header != Int.max else { return StaticBands() }
        return StaticBands(header: header, footer: footer)
    }

    mutating func update(top: SampledImage?, bottom: SampledImage?) {
        guard enabled, let top, let bottom, top.columns == bottom.columns else { return }
        let scorer = SimilarityScorer(top: top, bottom: bottom)
        guard let leading = scorer.leadingMatchingRows() else { return }
        header = min(header, leading, cap)
        footer = min(footer, scorer.trailingMatchingRows(), cap)
    }
}

/// The pixels the overlap search samples from one image: every 4th column of every row,
/// as Float planes per color channel (B, G, R), with even and odd rows stored separately so
/// that every 2nd row starting at any row is one contiguous run. A second, coarser set of
/// planes keeps only about 32 columns per row for cheap similarity estimates.
///
/// A class with raw storage, so that the hot loops pass plain pointers to vDSP without
/// the per-call array overhead of Debug builds.
private final class SampledImage {
    let height: Int
    /// Sampled pixels per row in the fine planes.
    let columns: Int
    /// Sampled pixels per row in the coarse planes.
    let coarseColumns: Int

    private let fine: UnsafeMutablePointer<Float>
    private let coarse: UnsafeMutablePointer<Float>

    init?(image: CGImage) {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        let bytesPerRow = width * 4
        let columnStep = 4
        let columns = (width + columnStep - 1) / columnStep
        let coarseStep = max(1, columns / 32)
        let coarseColumns = (columns + coarseStep - 1) / coarseStep

        // Render once into BGRA8. Row 0 of the buffer is the top of the image.
        let pixels = UnsafeMutablePointer<UInt8>.allocate(capacity: bytesPerRow * height)
        defer { pixels.deallocate() }
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(
            data: pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        self.height = height
        self.columns = columns
        self.coarseColumns = coarseColumns
        fine = .allocate(capacity: 3 * height * columns)
        coarse = .allocate(capacity: 3 * height * coarseColumns)

        for row in 0..<height {
            for channel in 0..<3 {
                let source = pixels + row * bytesPerRow + channel
                vDSP_vfltu8(
                    source, vDSP_Stride(columnStep * 4),
                    Self.rowStart(fine, row: row, channel: channel, height: height, columns: columns), 1,
                    vDSP_Length(columns)
                )
                vDSP_vfltu8(
                    source, vDSP_Stride(columnStep * coarseStep * 4),
                    Self.rowStart(coarse, row: row, channel: channel, height: height, columns: coarseColumns), 1,
                    vDSP_Length(coarseColumns)
                )
            }
        }
    }

    deinit {
        fine.deallocate()
        coarse.deallocate()
    }

    /// The fine samples of `channel` from `row` on: `row`, `row + 2`, ... back to back.
    func fineRows(from row: Int, channel: Int) -> UnsafePointer<Float> {
        UnsafePointer(Self.rowStart(fine, row: row, channel: channel, height: height, columns: columns))
    }

    /// The coarse samples of `channel` from `row` on: `row`, `row + 2`, ... back to back.
    func coarseRows(from row: Int, channel: Int) -> UnsafePointer<Float> {
        UnsafePointer(Self.rowStart(coarse, row: row, channel: channel, height: height, columns: coarseColumns))
    }

    /// Layout: even rows of B, G, R, then odd rows of B, G, R.
    private static func rowStart(
        _ base: UnsafeMutablePointer<Float>, row: Int, channel: Int, height: Int, columns: Int
    ) -> UnsafeMutablePointer<Float> {
        let evenRows = (height + 1) / 2
        let oddRows = height / 2
        let parityStart = row % 2 == 0 ? 0 : 3 * evenRows * columns
        let planeRows = row % 2 == 0 ? evenRows : oddRows
        return base + parityStart + channel * planeRows * columns + (row / 2) * columns
    }
}

/// Computes overlap similarities between two sampled images with vDSP.
///
/// Overlaps are measured within the scrolling middle of each image: its rows without the
/// static header and footer bands.
private final class SimilarityScorer {
    /// Two sampled pixels match when no color channel differs by more than this
    /// (allows for compression artifacts and scroll blur).
    private static let channelTolerance: Float = 25
    /// For static band detection, two rows match when at most this fraction of their
    /// samples differ (e.g. a blinking caret or a spinner in a toolbar).
    private static let rowMismatchFraction = 0.01

    let top: SampledImage
    let bottom: SampledImage
    /// First row of the scrolling middle in both images.
    let middleStart: Int
    let topHeight: Int
    let bottomHeight: Int
    private let capacity: Int
    private let maxDifference: UnsafeMutablePointer<Float>
    private let channelDifference: UnsafeMutablePointer<Float>

    init(top: SampledImage, bottom: SampledImage, bands: StaticBands = StaticBands()) {
        self.top = top
        self.bottom = bottom
        middleStart = bands.header
        topHeight = max(0, top.height - bands.header - bands.footer)
        bottomHeight = max(0, bottom.height - bands.header - bands.footer)
        capacity = ((max(top.height, bottom.height) + 1) / 2) * top.columns
        maxDifference = .allocate(capacity: capacity)
        channelDifference = .allocate(capacity: capacity)
    }

    deinit {
        maxDifference.deallocate()
        channelDifference.deallocate()
    }

    /// Similarity of an overlap of `overlap` rows: every 2nd row of the bottom rows of `top`
    /// against the top rows of `bottom`. With `coarse`, only about 32 columns per row are
    /// compared, which estimates the similarity cheaply.
    func similarity(overlap: Int, coarse: Bool) -> Float {
        matchFraction(
            topStartRow: middleStart + topHeight - overlap, bottomStartRow: middleStart, rowCount: overlap, coarse: coarse
        )
    }

    /// Similarity of the two images compared row for row without any shift.
    func unshiftedSimilarity() -> Float {
        matchFraction(topStartRow: middleStart, bottomStartRow: middleStart, rowCount: min(topHeight, bottomHeight), coarse: false)
    }

    /// Number of rows at the top of the middle of `bottom` whose samples all match its first
    /// row. Overlaps no larger than this compare a featureless region.
    func leadingBlankRowsOfBottom() -> Int {
        guard bottomHeight > 1 else { return bottomHeight }
        for row in 1..<bottomHeight
        where mismatchingSamples(topRow: middleStart, bottomRow: middleStart + row, bothFromBottom: true) > 0 {
            return row
        }
        return bottomHeight
    }

    /// Number of rows at the top of the images that match row for row, or nil if every row
    /// matches (the images are the same). Only for images of the same size.
    func leadingMatchingRows() -> Int? {
        for row in 0..<top.height where !rowsMatch(row, row) {
            return row
        }
        return nil
    }

    /// Number of rows at the bottom of the images that match row for row. Only for images
    /// of the same size.
    func trailingMatchingRows() -> Int {
        for offset in 0..<top.height where !rowsMatch(top.height - 1 - offset, bottom.height - 1 - offset) {
            return offset
        }
        return top.height
    }

    private func rowsMatch(_ topRow: Int, _ bottomRow: Int) -> Bool {
        let allowed = Int(Double(top.columns) * Self.rowMismatchFraction)
        return mismatchingSamples(topRow: topRow, bottomRow: bottomRow, bothFromBottom: false) <= allowed
    }

    /// Number of fine samples in `topRow` of `top` (or of `bottom`, with `bothFromBottom`)
    /// that differ from `bottomRow` of `bottom`.
    private func mismatchingSamples(topRow: Int, bottomRow: Int, bothFromBottom: Bool) -> Int {
        let columns = vDSP_Length(bottom.columns)
        let first = bothFromBottom ? bottom : top
        for channel in 0..<3 {
            let destination = channel == 0 ? maxDifference : channelDifference
            vDSP_vsub(
                first.fineRows(from: topRow, channel: channel), 1,
                bottom.fineRows(from: bottomRow, channel: channel), 1,
                destination, 1, columns
            )
            if channel > 0 {
                vDSP_vmaxmg(maxDifference, 1, channelDifference, 1, maxDifference, 1, columns)
            }
        }
        return Int(countAboveTolerance(count: columns))
    }

    /// Fraction of matching samples between every 2nd row of `top` from `topStartRow` and
    /// every 2nd row of `bottom` from `bottomStartRow`, over `rowCount` rows.
    private func matchFraction(topStartRow: Int, bottomStartRow: Int, rowCount: Int, coarse: Bool) -> Float {
        let rowLength = coarse ? top.coarseColumns : top.columns
        let samples = ((rowCount + 1) / 2) * rowLength
        guard samples > 0, samples <= capacity else { return 0 }
        let count = vDSP_Length(samples)

        for channel in 0..<3 {
            let topRows = coarse ? top.coarseRows(from: topStartRow, channel: channel) : top.fineRows(from: topStartRow, channel: channel)
            let bottomRows = coarse
                ? bottom.coarseRows(from: bottomStartRow, channel: channel)
                : bottom.fineRows(from: bottomStartRow, channel: channel)
            // vDSP_vsub computes the second operand minus the first.
            vDSP_vsub(bottomRows, 1, topRows, 1, channel == 0 ? maxDifference : channelDifference, 1, count)
            if channel > 0 {
                // Largest absolute channel difference so far.
                vDSP_vmaxmg(maxDifference, 1, channelDifference, 1, maxDifference, 1, count)
            }
        }

        return Float(samples - Int(countAboveTolerance(count: count))) / Float(samples)
    }

    /// Counts the first `count` largest channel differences that exceed the tolerance.
    /// The differences are whole numbers, so the half-way limit has no ties.
    private func countAboveTolerance(count: vDSP_Length) -> vDSP_Length {
        var low: Float = -1
        var high: Float = Self.channelTolerance + 0.5
        var belowLow: vDSP_Length = 0
        var aboveHigh: vDSP_Length = 0
        vDSP_vclipc(maxDifference, 1, &low, &high, maxDifference, 1, count, &belowLow, &aboveHigh)
        return aboveHigh
    }
}
