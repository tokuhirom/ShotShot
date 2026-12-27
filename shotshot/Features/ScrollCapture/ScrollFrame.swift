import Accelerate
import Foundation

/// One captured frame of the scrolling region: its pixels, and what `ScrollShiftEstimator`
/// needs to compare it with another frame.
///
/// Everything is computed once in `init` and never changes afterwards. A class with raw
/// storage, so that the vDSP calls get plain pointers without the per-call array overhead of
/// Debug builds (the unit tests run in Debug).
final class ScrollFrame {
    /// Two samples whose luminance differs by at most this much are the same content. Leaves
    /// room for rounding in color conversion and for slightly different antialiasing.
    static let tolerance: Float = 20
    /// At most about this many columns are sampled per row.
    private static let targetColumns = 280

    let width: Int
    let height: Int
    /// BGRA pixels, top row first, without padding between the rows.
    let pixels: UnsafeMutablePointer<UInt8>
    /// Sampled pixels per row in `luminance` and `structure`.
    let columns: Int
    /// `height` rows of `columns` luminance samples.
    let luminance: UnsafeMutablePointer<Float>
    /// The structure in letters, icons and sharp photos.
    let structure: ScrollStructure
    /// The structure in soft photos and gradients, which hardly differ between close samples.
    /// Rarely needed, so computed on demand.
    private(set) lazy var softStructure = ScrollStructure(
        luminance: luminance, height: height, columns: columns, rowReach: 24, columnReach: 8
    )

    var bytesPerRow: Int { width * 4 }

    /// Copies a BGRA image. Returns nil when it is too small to compare.
    init?(bgra source: UnsafeRawPointer, bytesPerRow sourceBytesPerRow: Int, width: Int, height: Int) {
        guard width >= 16, height >= 16, sourceBytesPerRow >= width * 4 else { return nil }
        let step = max(2, (width + Self.targetColumns - 1) / Self.targetColumns)
        self.width = width
        self.height = height
        columns = width / step
        let count = height * columns

        pixels = .allocate(capacity: width * 4 * height)
        for row in 0..<height {
            memcpy(pixels + row * width * 4, source + row * sourceBytesPerRow, width * 4)
        }

        luminance = .allocate(capacity: count)
        Self.sampleLuminance(of: pixels, bytesPerRow: width * 4, step: step, height: height, columns: columns, into: luminance)
        structure = ScrollStructure(luminance: luminance, height: height, columns: columns, rowReach: 6, columnReach: 2)
    }

    deinit {
        pixels.deallocate()
        luminance.deallocate()
    }

    private static func sampleLuminance(
        of pixels: UnsafePointer<UInt8>, bytesPerRow: Int, step: Int, height: Int, columns: Int,
        into luminance: UnsafeMutablePointer<Float>
    ) {
        let channel = UnsafeMutablePointer<Float>.allocate(capacity: columns)
        defer { channel.deallocate() }
        let length = vDSP_Length(columns)
        // Blue, green, red.
        var weights: [Float] = [0.2, 0.5, 0.3]
        for row in 0..<height {
            let source = pixels + row * bytesPerRow + (step / 2) * 4
            let destination = luminance + row * columns
            vDSP_vclr(destination, 1, length)
            for index in 0..<3 {
                vDSP_vfltu8(source + index, vDSP_Stride(step * 4), channel, 1, length)
                vDSP_vsma(channel, 1, &weights[index], destination, 1, destination, 1, length)
            }
        }
    }

    /// Replaces every value with 1 if it is above `threshold`, or 0 if not.
    static func markAbove(_ threshold: Float, _ values: UnsafeMutablePointer<Float>, count: Int) {
        // vDSP_vlim maps values below the limit to -half and the others to +half.
        var limit = threshold.nextUp
        var half: Float = 0.5
        vDSP_vlim(values, 1, &limit, &half, values, 1, vDSP_Length(count))
        vDSP_vsadd(values, 1, &half, values, 1, vDSP_Length(count))
    }
}

/// Marks the samples of a frame that show structure: those that differ both from the sample
/// `rowReach` rows above and from one `columnReach` samples beside them. Backgrounds, margins
/// and long straight lines look the same wherever they are placed, so they say nothing about
/// how far the page moved, and are not structure.
final class ScrollStructure {
    /// Higher than `ScrollFrame.tolerance`, so that a structure sample never matches the plain
    /// background it stands out from.
    private static let threshold: Float = 24

    /// How far up the marks depend on the content.
    let rowReach: Int
    /// 1 for structure, 0 for the rest, laid out like `ScrollFrame.luminance`.
    let marks: UnsafeMutablePointer<Float>

    init(luminance: UnsafePointer<Float>, height: Int, columns: Int, rowReach: Int, columnReach: Int) {
        let rowReach = min(rowReach, height - 1)
        let columnReach = min(columnReach, columns - 1)
        let count = height * columns
        self.rowReach = rowReach
        marks = .allocate(capacity: count)
        let vertical = UnsafeMutablePointer<Float>.allocate(capacity: count)
        let horizontal = UnsafeMutablePointer<Float>.allocate(capacity: count)
        defer {
            vertical.deallocate()
            horizontal.deallocate()
        }

        // Difference from the sample above; none for the first rows.
        let skipped = rowReach * columns
        vDSP_vclr(vertical, 1, vDSP_Length(skipped))
        vDSP_vsub(luminance, 1, luminance + skipped, 1, vertical + skipped, 1, vDSP_Length(count - skipped))
        vDSP_vabs(vertical, 1, vertical, 1, vDSP_Length(count))

        // Difference from the sample to the right; none for the last columns, whose successors
        // in memory are in the next row.
        let withSuccessor = vDSP_Length(count - columnReach)
        vDSP_vsub(luminance, 1, luminance + columnReach, 1, horizontal, 1, withSuccessor)
        vDSP_vabs(horizontal, 1, horizontal, 1, withSuccessor)
        for column in (columns - columnReach)..<columns {
            vDSP_vclr(horizontal + column, vDSP_Stride(columns), vDSP_Length(height))
        }
        // The larger of the differences to either side.
        memcpy(marks, horizontal, columnReach * MemoryLayout<Float>.stride)
        vDSP_vmax(horizontal, 1, horizontal + columnReach, 1, marks + columnReach, 1, withSuccessor)

        vDSP_vmin(marks, 1, vertical, 1, marks, 1, vDSP_Length(count))
        ScrollFrame.markAbove(Self.threshold, marks, count: count)
    }

    deinit {
        marks.deallocate()
    }
}
