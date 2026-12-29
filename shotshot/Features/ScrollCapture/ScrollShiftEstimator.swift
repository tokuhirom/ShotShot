import Accelerate
import Foundation

/// How far the page moved between two frames.
enum ScrollShift: Equatable, Sendable {
    /// The page did not move. Something on it may have changed by itself (a video, a caret).
    case unmoved
    /// The content moved up by `rows` pixels (down, when negative: the user scrolled back).
    /// `header` and `footer` rows at the edges of the frame did not move with it.
    case moved(rows: Int, header: Int, footer: Int)
    /// The frames have no provable overlap, or more than one possible one.
    case unknown
}

/// Finds the vertical shift between two frames of the same region, or reports that it cannot
/// be told. A wrong shift silently ruins the stitched image, while an unknown one only means
/// that the user has to scroll back a little, so every doubt ends in `.unknown`.
///
/// 1. Only *moving structure* counts as evidence: samples that are structure (see
///    `ScrollStructure`) and that changed between the frames. This leaves out blank
///    areas, which fit anywhere, and sticky headers and sidebars, which fit a shift of zero.
/// 2. Every possible shift, in both directions, is rated cheaply with a few numbers per row.
/// 3. The best few are checked against the evidence in the whole overlap, tile by tile. The
///    tiles that agree must hold a fair share of the evidence. The others may disagree: a
///    playing video agrees with no shift at all.
/// 4. The winner must beat every other candidate by evidence that tells the two apart. In a
///    table with identical rows several shifts fit equally well, and then the answer is
///    `.unknown`.
///
/// Not thread-safe: it reuses its working memory between calls.
final class ScrollShiftEstimator {
    private enum Limits {
        /// Structure samples needed to claim any movement.
        static let evidence: Float = 48
        static let agreeingTiles = 3
        /// Share of the evidence in the overlap that has to be in agreeing tiles, when the
        /// whole frame overlaps and when almost nothing does. A small overlap has to agree
        /// almost completely: with little to go by, the parts that all cards of a list have in
        /// common would be enough.
        static let agreeingShare: ClosedRange<Float> = 0.3...0.9
        /// A tile agrees with a shift when at most this share of its evidence contradicts it.
        static let tileMismatch: Float = 0.15
        /// Tiles with less evidence than this are not judged.
        static let tileEvidence: Float = 6
        /// Contradicting samples another candidate needs, beyond three times those of the
        /// winner, before it is ruled out.
        static let distinguishing: Float = 12
        /// Share of a row's samples that may change in a row that counts as static (e.g. a
        /// blinking caret in a header).
        static let staticRowChange: Float = 0.01
        /// A column moved when more than this share of its structure changed.
        static let staticColumnChange: Float = 0.03
        /// Shifts rated worse than this are not worth checking.
        static let rating: Float = 0.8
        /// Without evidence, the page still counts as unmoved when less than this share of the
        /// samples changed.
        static let unmovedChange: Float = 0.01
        /// Candidates rated this much worse than the best one are not checked further.
        static let ratingMargin: Float = 0.25
        static let candidates = 8
        /// Shifts this close to each other are the same answer, a little blurred.
        static let samePeak = 2
    }

    private static let bands = 8
    private static let tileRows = 32

    private let height: Int
    private let columns: Int
    /// Only every `rowStep`th row of the new frame is used to rate the shifts.
    private let rowStep: Int
    /// `columns` x `bands` matrix that sums the samples of each band.
    private let bandSelector: UnsafeMutablePointer<Float>
    /// The same, without the columns that did not move.
    private let movingBandSelector: UnsafeMutablePointer<Float>

    // Working memory: one value per sample.
    private let changed: UnsafeMutablePointer<Float>
    private let referenceEvidence: UnsafeMutablePointer<Float>
    private let frameEvidence: UnsafeMutablePointer<Float>
    private let scratch: UnsafeMutablePointer<Float>
    private let weights: UnsafeMutablePointer<Float>
    /// One value per row and band.
    private let rowSums: UnsafeMutablePointer<Float>
    private let rowMismatches: UnsafeMutablePointer<Float>

    init(height: Int, columns: Int) {
        self.height = height
        self.columns = columns
        rowStep = max(1, height / 600)
        let samples = height * columns
        bandSelector = .allocate(capacity: columns * Self.bands)
        bandSelector.initialize(repeating: 0, count: columns * Self.bands)
        movingBandSelector = .allocate(capacity: columns * Self.bands)
        movingBandSelector.initialize(repeating: 0, count: columns * Self.bands)
        for column in 0..<columns {
            bandSelector[column * Self.bands + column * Self.bands / columns] = 1
        }
        changed = .allocate(capacity: samples)
        referenceEvidence = .allocate(capacity: samples)
        frameEvidence = .allocate(capacity: samples)
        scratch = .allocate(capacity: samples)
        weights = .allocate(capacity: samples)
        rowSums = .allocate(capacity: height * Self.bands)
        rowMismatches = .allocate(capacity: height * Self.bands)
    }

    deinit {
        for buffer in [bandSelector, movingBandSelector, changed, referenceEvidence, frameEvidence, scratch, weights, rowSums, rowMismatches] {
            buffer.deallocate()
        }
    }

    /// The shift from `reference` to `frame`.
    func shift(from reference: ScrollFrame, to frame: ScrollFrame) -> ScrollShift {
        guard reference.height == height, frame.height == height,
              reference.columns == columns, frame.columns == columns, reference.width == frame.width else {
            return .unknown
        }
        guard let middle = findMovingRows(reference, frame) else { return .unmoved }
        let result = shift(from: reference, reference.structure, to: frame, frame.structure, middle: middle)
        guard case .nothingFits = result else { return result.shift }
        return shift(from: reference, reference.softStructure, to: frame, frame.softStructure, middle: middle).shift
    }

    private enum Finding {
        case shift(ScrollShift)
        /// Not even one candidate is plausible.
        case nothingFits

        var shift: ScrollShift {
            if case .shift(let shift) = self { return shift }
            return .unknown
        }
    }

    private func shift(
        from reference: ScrollFrame, _ referenceStructure: ScrollStructure,
        to frame: ScrollFrame, _ frameStructure: ScrollStructure,
        middle: Range<Int>
    ) -> Finding {
        let samples = vDSP_Length(height * columns)
        vDSP_vmul(referenceStructure.marks, 1, changed, 1, referenceEvidence, 1, samples)
        vDSP_vmul(frameStructure.marks, 1, changed, 1, frameEvidence, 1, samples)

        let stillness = measureStillness(frameStructure)
        guard stillness.movingEvidence >= Limits.evidence else {
            // Too little to go by. A small change is a caret or a spinner; a large one may be a
            // scroll of something without any detail.
            return changedShare(in: middle) < Limits.unmovedChange ? .shift(.unmoved) : .nothingFits
        }

        // What counts as structure in the first moving rows depends on the static rows above
        // them, so those rows cannot be compared.
        let rows = min(middle.lowerBound + frameStructure.rowReach, middle.upperBound)..<middle.upperBound
        // The overlap must keep a part of the rows that is worth checking.
        let maxShift = rows.count - max(24, rows.count / 5)
        guard maxShift > 0 else { return .nothingFits }
        findMovingColumns(frameStructure, rows: rows)
        let frameSummary = summarizeRows(frame, frameStructure, rows: rows)
        let referenceSummary = summarizeRows(reference, referenceStructure, rows: rows)
        let ratings = rateShifts(referenceSummary, frameSummary, maxShift: maxShift)
        let fits = Self.bestCandidates(ratings, maxShift: maxShift)
            .map { checkFit(shift: $0, reference, frame, rows: rows) }

        let plausible = fits.filter(\.isPlausible)
        guard !plausible.isEmpty else {
            // Something moves inside a page that stands still, or nothing fits at all.
            return stillness.isStill ? .shift(.unmoved) : .nothingFits
        }
        let winners = plausible.filter { fit in fits.allSatisfy { fit.rulesOut($0) } }
        guard winners.count == 1, let best = winners.first else { return .shift(.unknown) }
        if stillness.isStill && !best.coversHeight(of: rows) { return .shift(.unmoved) }
        return .shift(.moved(rows: best.shift, header: middle.lowerBound, footer: height - middle.upperBound))
    }

    // MARK: - Evidence

    /// Marks the changed samples and returns the rows between the static rows at the top and
    /// the bottom, or nil if no row changed.
    private func findMovingRows(_ reference: ScrollFrame, _ frame: ScrollFrame) -> Range<Int>? {
        let samples = vDSP_Length(height * columns)
        vDSP_vsub(reference.luminance, 1, frame.luminance, 1, changed, 1, samples)
        vDSP_vabs(changed, 1, changed, 1, samples)
        ScrollFrame.markAbove(ScrollFrame.tolerance, changed, count: height * columns)

        let allowed = Float(columns) * Limits.staticRowChange
        func isStatic(_ row: Int) -> Bool {
            var sum: Float = 0
            vDSP_sve(changed + row * columns, 1, &sum, vDSP_Length(columns))
            return sum <= allowed
        }
        guard let first = (0..<height).first(where: { !isStatic($0) }),
              let last = (0..<height).last(where: { !isStatic($0) }) else { return nil }
        return first..<(last + 1)
    }

    private func changedShare(in rows: Range<Int>) -> Float {
        var sum: Float = 0
        vDSP_sve(changed + rows.lowerBound * columns, 1, &sum, vDSP_Length(rows.count * columns))
        return sum / Float(height * columns)
    }

    private struct Stillness {
        /// Moving structure in the frame.
        var movingEvidence: Float = 0
        /// Most of the structure around the moving samples stands still, as around a video on a
        /// page that is not scrolled. In a scrolled page, whole columns move.
        var isStill = false
    }

    private func measureStillness(_ structure: ScrollStructure) -> Stillness {
        sumBands(structure.marks, rows: height, into: rowSums)
        sumBands(frameEvidence, rows: height, into: rowMismatches)
        var result = Stillness()
        var still: Float = 0
        for band in 0..<Self.bands {
            var all: Float = 0
            var moving: Float = 0
            vDSP_sve(rowSums + band, vDSP_Stride(Self.bands), &all, vDSP_Length(height))
            vDSP_sve(rowMismatches + band, vDSP_Stride(Self.bands), &moving, vDSP_Length(height))
            result.movingEvidence += moving
            if moving < all / 2 { still += moving }
        }
        result.isStill = still > result.movingEvidence / 2
        return result
    }

    /// Sums each row's samples per band: `rows` x `bands` values.
    private func sumBands(
        _ samples: UnsafePointer<Float>, rows: Int, selector: UnsafePointer<Float>? = nil, into sums: UnsafeMutablePointer<Float>
    ) {
        vDSP_mmul(
            samples, 1, selector ?? UnsafePointer(bandSelector), 1, sums, 1,
            vDSP_Length(rows), vDSP_Length(Self.bands), vDSP_Length(columns)
        )
    }

    // MARK: - Rating every shift

    /// Rates the shifts `-maxShift...maxShift`: 0 when the structure of the two frames is the
    /// same in the overlap, 1 when it has nothing in common. Infinite without structure.
    ///
    /// Each row is reduced to one number per band, from the columns that moved. A band's
    /// disagreement is capped, so that a video in some of the bands cannot drown the others.
    private func rateShifts(_ reference: RowSummary, _ frame: RowSummary, maxShift: Int) -> [Float] {
        let rows = frame.rows
        let step = rowStep
        let differences = UnsafeMutablePointer<Float>.allocate(capacity: frame.planeRows)
        defer { differences.deallocate() }

        return (-maxShift...maxShift).map { shift in
            // Rows `index * step` of the frame against rows `index * step + shift` of the reference.
            let firstIndex = shift >= 0 ? 0 : (-shift + step - 1) / step
            let endIndex = (min(rows, rows - shift) + step - 1) / step
            guard endIndex > firstIndex else { return .infinity }
            let phase = ((shift % step) + step) % step
            let offset = (shift - phase) / step
            let count = endIndex - firstIndex

            var disagreement: Float = 0
            var total: Float = 0
            for band in 0..<Self.bands {
                let referenceStart = firstIndex + offset
                let evidence = frame.sum(band: band, phase: 0, from: firstIndex, to: endIndex)
                    + reference.sum(band: band, phase: phase, from: referenceStart, to: endIndex + offset)
                guard evidence > 0 else { continue }
                vDSP_vsub(
                    reference.plane(band: band, phase: phase) + referenceStart, 1,
                    frame.plane(band: band, phase: 0) + firstIndex, 1,
                    differences, 1, vDSP_Length(count)
                )
                var difference: Float = 0
                vDSP_svemg(differences, 1, &difference, vDSP_Length(count))
                disagreement += min(1, 2 * difference / evidence) * evidence
                total += evidence
            }
            // The sums are luminance-weighted; one sample adds about 100.
            guard total * Float(step) >= Limits.evidence * 100 else { return .infinity }
            return disagreement / total
        }
    }

    /// Limits `movingBandSelector` to the columns that moved, leaving out those of a sidebar.
    ///
    /// Not single samples, as in the evidence: in a list of similar rows, a sample can look
    /// unchanged in one frame while its counterpart in the other one does not, and the right
    /// shift would then be rated badly.
    private func findMovingColumns(_ structure: ScrollStructure, rows: Range<Int>) {
        let start = rows.lowerBound * columns
        for column in 0..<columns {
            var all: Float = 0
            var moving: Float = 0
            vDSP_sve(structure.marks + start + column, vDSP_Stride(columns), &all, vDSP_Length(rows.count))
            vDSP_sve(frameEvidence + start + column, vDSP_Stride(columns), &moving, vDSP_Length(rows.count))
            movingBandSelector[column * Self.bands + column * Self.bands / columns] = moving > all * Limits.staticColumnChange ? 1 : 0
        }
    }

    /// Reduces the moving rows to one number per band: the luminance of their structure samples
    /// in moving columns, offset so that black ones count, too.
    private func summarizeRows(_ frame: ScrollFrame, _ structure: ScrollStructure, rows: Range<Int>) -> RowSummary {
        let start = rows.lowerBound * columns
        let count = vDSP_Length(rows.count * columns)
        var offset: Float = 64
        vDSP_vsadd(frame.luminance + start, 1, &offset, scratch, 1, count)
        vDSP_vmul(scratch, 1, structure.marks + start, 1, scratch, 1, count)
        sumBands(scratch, rows: rows.count, selector: movingBandSelector, into: rowSums)
        return RowSummary(rowSums, rows: rows.count, bands: Self.bands, step: rowStep)
    }

    /// One number per row and band of a frame, split into planes by band and by row modulo
    /// `step`, so that the rows compared at any shift are contiguous.
    private final class RowSummary {
        let rows: Int
        /// Rows per plane.
        let planeRows: Int
        private let step: Int
        private let values: UnsafeMutablePointer<Float>
        /// Running totals of each plane, one more than its rows, to get the sum of any range.
        private let totals: UnsafeMutablePointer<Float>

        init(_ rowSums: UnsafePointer<Float>, rows: Int, bands: Int, step: Int) {
            self.rows = rows
            self.step = step
            planeRows = (rows + step - 1) / step
            values = .allocate(capacity: bands * step * planeRows)
            values.initialize(repeating: 0, count: bands * step * planeRows)
            totals = .allocate(capacity: bands * step * (planeRows + 1))
            for band in 0..<bands {
                for row in 0..<rows {
                    values[(band * step + row % step) * planeRows + row / step] = rowSums[row * bands + band]
                }
            }
            for plane in 0..<(bands * step) {
                var total: Float = 0
                let planeTotals = totals + plane * (planeRows + 1)
                planeTotals[0] = 0
                for index in 0..<planeRows {
                    total += values[plane * planeRows + index]
                    planeTotals[index + 1] = total
                }
            }
        }

        deinit {
            values.deallocate()
            totals.deallocate()
        }

        func plane(band: Int, phase: Int) -> UnsafePointer<Float> {
            UnsafePointer(values + (band * step + phase) * planeRows)
        }

        func sum(band: Int, phase: Int, from start: Int, to end: Int) -> Float {
            let planeTotals = totals + (band * step + phase) * (planeRows + 1)
            return planeTotals[end] - planeTotals[start]
        }
    }

    /// The best-rated shifts that are better than their neighbors, best first.
    private static func bestCandidates(_ ratings: [Float], maxShift: Int) -> [Int] {
        var peaks: [Int] = []
        for index in ratings.indices where ratings[index] <= Limits.rating {
            let left = index > 0 ? ratings[index - 1] : .infinity
            let right = index + 1 < ratings.count ? ratings[index + 1] : .infinity
            if ratings[index] < left && ratings[index] <= right {
                peaks.append(index)
            }
        }
        peaks.sort { ratings[$0] < ratings[$1] }
        guard let best = peaks.first else { return [] }
        return peaks.prefix(Limits.candidates)
            .filter { ratings[$0] <= ratings[best] + Limits.ratingMargin }
            .map { $0 - maxShift }
    }

    // MARK: - Checking a candidate

    /// The evidence for and against one shift, per tile of the frame.
    private struct Fit {
        let shift: Int
        /// Structure samples of either frame in each tile of the overlap.
        var evidence: [Float]
        /// Those that differ between the frames.
        var mismatch: [Float]
        private(set) var total: Float = 0
        /// Evidence in the tiles that agree with the shift.
        private(set) var agreeing: Float = 0
        private(set) var agreeingTiles: [Int] = []
        /// Share of `total` that `agreeing` must reach.
        private let requiredShare: Float

        /// - Parameter overlap: the share of the moving rows that overlap.
        init(shift: Int, overlap: Float, evidence: [Float], mismatch: [Float]) {
            self.shift = shift
            let shares = Limits.agreeingShare
            requiredShare = shares.upperBound - (shares.upperBound - shares.lowerBound) * overlap
            self.evidence = evidence
            self.mismatch = mismatch
            for tile in evidence.indices {
                total += evidence[tile]
                guard evidence[tile] >= Limits.tileEvidence,
                      mismatch[tile] <= evidence[tile] * Limits.tileMismatch else { continue }
                agreeing += evidence[tile]
                agreeingTiles.append(tile)
            }
        }

        var isPlausible: Bool {
            agreeing >= Limits.evidence && agreeingTiles.count >= Limits.agreeingTiles
                && agreeing >= total * requiredShare
        }

        /// Whether `other` is out of the question if this shift is right: it has too little
        /// evidence of its own, or what supports this shift speaks against it.
        func rulesOut(_ other: Fit) -> Bool {
            guard abs(other.shift - shift) > Limits.samePeak, other.isPlausible else { return true }
            var against: Float = 0
            var own: Float = 0
            for tile in agreeingTiles where consistentBands[tile % ScrollShiftEstimator.bands] {
                against += other.mismatch[tile]
                own += mismatch[tile]
            }
            return against >= 3 * own + Limits.distinguishing
        }

        /// The bands that mostly agree with this shift. A few tiles that agree in a band that
        /// otherwise does not are luck: in a table, the numbers of two wrongly matched rows can
        /// have some digits in common.
        private var consistentBands: [Bool] {
            var all = [Float](repeating: 0, count: ScrollShiftEstimator.bands)
            var agreeing = all
            for tile in evidence.indices { all[tile % ScrollShiftEstimator.bands] += evidence[tile] }
            for tile in agreeingTiles { agreeing[tile % ScrollShiftEstimator.bands] += evidence[tile] }
            return all.indices.map { agreeing[$0] > all[$0] / 2 }
        }

        /// Whether the agreeing tiles are spread over at least half of `range`.
        func coversHeight(of range: Range<Int>) -> Bool {
            let rows = Set(agreeingTiles.map { $0 / ScrollShiftEstimator.bands })
            return rows.count * ScrollShiftEstimator.tileRows * 2 >= range.count
        }
    }

    private func checkFit(
        shift: Int, _ reference: ScrollFrame, _ frame: ScrollFrame, rows range: Range<Int>
    ) -> Fit {
        let firstRow = range.lowerBound + max(0, -shift)
        let endRow = range.upperBound - max(0, shift)
        let tiles = ((height + Self.tileRows - 1) / Self.tileRows) * Self.bands
        var evidence = [Float](repeating: 0, count: tiles)
        var mismatch = [Float](repeating: 0, count: tiles)
        let rows = endRow - firstRow
        let overlap = Float(max(0, rows)) / Float(range.count)
        guard rows > 0 else { return Fit(shift: shift, overlap: overlap, evidence: evidence, mismatch: mismatch) }
        let frameStart = firstRow * columns
        let referenceStart = (firstRow + shift) * columns
        let samples = vDSP_Length(rows * columns)

        vDSP_vmax(frameEvidence + frameStart, 1, referenceEvidence + referenceStart, 1, weights, 1, samples)
        vDSP_vsub(reference.luminance + referenceStart, 1, frame.luminance + frameStart, 1, scratch, 1, samples)
        vDSP_vabs(scratch, 1, scratch, 1, samples)
        ScrollFrame.markAbove(ScrollFrame.tolerance, scratch, count: rows * columns)
        vDSP_vmul(scratch, 1, weights, 1, scratch, 1, samples)

        sumBands(weights, rows: rows, into: rowSums)
        sumBands(scratch, rows: rows, into: rowMismatches)
        for row in 0..<rows {
            let tileStart = ((firstRow + row) / Self.tileRows) * Self.bands
            for band in 0..<Self.bands {
                evidence[tileStart + band] += rowSums[row * Self.bands + band]
                mismatch[tileStart + band] += rowMismatches[row * Self.bands + band]
            }
        }
        return Fit(shift: shift, overlap: overlap, evidence: evidence, mismatch: mismatch)
    }
}
