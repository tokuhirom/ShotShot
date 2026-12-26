import CoreGraphics
import Testing
@testable import ShotShot

struct ScrollDetectorTests {
    /// A page of horizontal "text lines" whose colors vary, drawn with an optional vertical scroll offset.
    private static func page(width: Int = 200, height: Int = 300, scrolledBy offset: Int = 0, blueOnly: Bool = false) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for line in 0..<60 {
            let y = line * 14 - offset
            let shade = CGFloat(line % 5) / 5
            let color = blueOnly
                ? CGColor(red: 1, green: 1, blue: shade, alpha: 1)  // differs from the white page in blue only
                : CGColor(red: shade, green: 0.2, blue: 1 - shade, alpha: 1)
            context.setFillColor(color)
            context.fill(CGRect(x: 10 + (line * 7) % 30, y: y, width: 120 + (line * 13) % 50, height: 8))
        }
        return context.makeImage()!
    }

    @Test func identicalImagesDoNotDiffer() {
        #expect(ScrollDetector.difference(between: Self.page(), and: Self.page()) == 0)
    }

    @Test func scrollingIsDetected() {
        let difference = ScrollDetector.difference(between: Self.page(), and: Self.page(scrolledBy: 40))
        #expect(difference > 0.03, "a 40 px scroll changed only \(difference * 100)% of pixels")
    }

    @Test func changesInBlueAreDetected() {
        // The detector used to compare alpha instead of blue, missing blue-only content.
        let difference = ScrollDetector.difference(
            between: Self.page(blueOnly: true),
            and: Self.page(scrolledBy: 40, blueOnly: true)
        )
        #expect(difference > 0.03, "blue-only content changed only \(difference * 100)%")
    }

    @Test func differentSizesCountAsCompletelyDifferent() {
        #expect(ScrollDetector.difference(between: Self.page(width: 200), and: Self.page(width: 100)) == 1)
    }
}
