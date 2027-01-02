import Accelerate
import CoreGraphics
import Foundation

/// The pixels of one auto-scroll capture that the analysis compares: every `columnStep`-th
/// pixel of every row, as R, G, B floats (0...255), row by row from the top.
///
/// Rows are contiguous, so a block of consecutive rows is one contiguous run, and comparing
/// two blocks is a single vDSP call.
struct AutoScrollFrame: Sendable, Equatable {
    /// Number of rows (the image height in pixels).
    let height: Int
    /// Floats per row: 3 per sampled pixel.
    let rowLength: Int
    /// `height * rowLength` values.
    let values: [Float]

    static let defaultColumnStep = 4

    init(height: Int, rowLength: Int, values: [Float]) {
        precondition(values.count == height * rowLength, "values must hold height * rowLength floats")
        self.height = height
        self.rowLength = rowLength
        self.values = values
    }

    /// Samples `image`. Returns nil for an empty image or when it cannot be rendered.
    init?(image: CGImage, columnStep: Int = defaultColumnStep) {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let rendered = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: bitmapInfo
            ) else {
                return false
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { return nil }

        let samples = (width + columnStep - 1) / columnStep
        let rowLength = samples * 3
        var values = [Float](repeating: 0, count: rowLength * height)
        pixels.withUnsafeBufferPointer { source in
            values.withUnsafeMutableBufferPointer { destination in
                guard let src = source.baseAddress, let dst = destination.baseAddress else { return }
                for row in 0..<height {
                    // BGRA in memory: channel 2 is red, 1 green, 0 blue; store them as R, G, B.
                    for (index, channel) in [2, 1, 0].enumerated() {
                        vDSP_vfltu8(
                            src + row * bytesPerRow + channel, vDSP_Stride(columnStep * 4),
                            dst + row * rowLength + index, 3,
                            vDSP_Length(samples)
                        )
                    }
                }
            }
        }
        self.init(height: height, rowLength: rowLength, values: values)
    }
}

/// Pixel comparisons between frames, used by the settle detection, the static band detection
/// and the offset search.
enum AutoScrollCompare {
    /// Two samples differ when a channel differs by more than this. Allows for the small
    /// rendering differences of the same content between two captures.
    static let channelTolerance: Float = 16
    /// Two rows match when at most this fraction of their samples differ (e.g. a blinking caret).
    static let rowMismatchFraction: Float = 0.01
    /// Two frames are the same when at most this fraction of all samples differ.
    static let frameMismatchFraction: Float = 0.001
    /// The static band detection leaves this fraction of the samples out at each side of a
    /// row. A selection that includes the window's edge has a scrollbar there whose thumb moves
    /// as the page scrolls, and the window's rounded corners; with them, the rows at the bottom
    /// stop matching once the thumb reaches them, the footer shrinks to nothing, and the
    /// window's bottom edge is repeated at every seam.
    static let bandEdgeFraction: Float = 0.05

    /// Whether two frames of the same size show the same picture.
    static func isSame(_ first: AutoScrollFrame, _ second: AutoScrollFrame) -> Bool {
        guard first.height == second.height, first.rowLength == second.rowLength else { return false }
        let count = first.values.count
        guard count > 0 else { return true }
        let differing = mismatches(first, from: 0, second, from: 0, count: count)
        return Float(differing) <= Float(count) * frameMismatchFraction
    }

    /// Whether row `firstRow` of `first` matches row `secondRow` of `second`.
    static func rowsMatch(_ first: AutoScrollFrame, _ firstRow: Int, _ second: AutoScrollFrame, _ secondRow: Int) -> Bool {
        let length = first.rowLength
        let differing = mismatches(first, from: firstRow * length, second, from: secondRow * length, count: length)
        return Float(differing) <= Float(length) * rowMismatchFraction
    }

    /// Whether row `row` of two same-sized frames matches, leaving out `bandEdgeFraction` of
    /// the samples at each side.
    static func bandRowsMatch(_ first: AutoScrollFrame, _ second: AutoScrollFrame, row: Int) -> Bool {
        let samples = first.rowLength / 3
        let margin = samples > 2 ? max(1, Int((Float(samples) * bandEdgeFraction).rounded(.up))) : 0
        let count = (samples - 2 * margin) * 3
        guard count > 0 else { return rowsMatch(first, row, second, row) }
        let start = row * first.rowLength + margin * 3
        let differing = mismatches(first, from: start, second, from: start, count: count)
        return Float(differing) <= Float(count) * rowMismatchFraction
    }

    /// Number of rows at the top of two same-sized frames that match row for row (without
    /// their sides, see `bandRowsMatch`), or nil if all of them do (the frames are the same).
    static func leadingMatchingRows(_ first: AutoScrollFrame, _ second: AutoScrollFrame) -> Int? {
        for row in 0..<first.height where !bandRowsMatch(first, second, row: row) {
            return row
        }
        return nil
    }

    /// Number of rows at the bottom of two same-sized frames that match row for row (without
    /// their sides, see `bandRowsMatch`).
    static func trailingMatchingRows(_ first: AutoScrollFrame, _ second: AutoScrollFrame) -> Int {
        for offset in 0..<first.height where !bandRowsMatch(first, second, row: first.height - 1 - offset) {
            return offset
        }
        return first.height
    }

    /// Mean absolute difference (0...255) between `rows` rows of `first` from `firstRow` and
    /// of `second` from `secondRow`.
    static func meanDifference(
        _ first: AutoScrollFrame, from firstRow: Int, _ second: AutoScrollFrame, from secondRow: Int, rows: Int
    ) -> Float {
        let count = rows * first.rowLength
        guard count > 0 else { return .infinity }
        var difference = [Float](repeating: 0, count: count)
        var mean: Float = 0
        first.values.withUnsafeBufferPointer { a in
            second.values.withUnsafeBufferPointer { b in
                guard let a = a.baseAddress, let b = b.baseAddress else { return }
                vDSP_vsub(a + firstRow * first.rowLength, 1, b + secondRow * second.rowLength, 1, &difference, 1, vDSP_Length(count))
                vDSP_meamgv(difference, 1, &mean, vDSP_Length(count))
            }
        }
        return mean
    }

    /// Number of samples among `count` values from the given offsets whose absolute
    /// difference exceeds `channelTolerance`.
    private static func mismatches(
        _ first: AutoScrollFrame, from firstStart: Int, _ second: AutoScrollFrame, from secondStart: Int, count: Int
    ) -> Int {
        var difference = [Float](repeating: 0, count: count)
        var aboveHigh: vDSP_Length = 0
        first.values.withUnsafeBufferPointer { a in
            second.values.withUnsafeBufferPointer { b in
                guard let a = a.baseAddress, let b = b.baseAddress else { return }
                vDSP_vsub(a + firstStart, 1, b + secondStart, 1, &difference, 1, vDSP_Length(count))
                vDSP_vabs(difference, 1, &difference, 1, vDSP_Length(count))
                // The differences are whole numbers, so the half-way limit has no ties.
                var low: Float = -1
                var high: Float = channelTolerance + 0.5
                var belowLow: vDSP_Length = 0
                vDSP_vclipc(difference, 1, &low, &high, &difference, 1, vDSP_Length(count), &belowLow, &aboveHigh)
            }
        }
        return Int(aboveHigh)
    }
}
