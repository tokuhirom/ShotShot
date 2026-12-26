import CoreGraphics
import Testing
@testable import ShotShot

struct AnnotationTests {
    @Test func mosaicBoundsAreNormalizedWithoutMargin() {
        let annotation = Annotation(
            type: .mosaic,
            startPoint: CGPoint(x: 110, y: 80),
            endPoint: CGPoint(x: 10, y: 20)
        )
        #expect(annotation.bounds() == CGRect(x: 10, y: 20, width: 100, height: 60))
    }

    @Test func rectangleBoundsIncludeLineWidthMargin() {
        let annotation = Annotation(
            type: .rectangle,
            startPoint: CGPoint(x: 10, y: 20),
            endPoint: CGPoint(x: 110, y: 80),
            lineWidth: 4
        )
        // margin = lineWidth + 4
        #expect(annotation.bounds() == CGRect(x: 2, y: 12, width: 116, height: 76))
    }

    @Test func arrowBoundsIncludeArrowheadMargin() {
        let annotation = Annotation(
            type: .arrow,
            startPoint: CGPoint(x: 100, y: 100),
            endPoint: CGPoint(x: 50, y: 150),
            lineWidth: 2
        )
        // margin = lineWidth * 6
        #expect(annotation.bounds() == CGRect(x: 38, y: 88, width: 74, height: 74))
    }

    @Test func emptyTextHasNoTextBounds() {
        let annotation = Annotation(type: .text, startPoint: .zero, endPoint: .zero, text: "")
        #expect(annotation.textBounds() == nil)
    }

    @Test func textBoundsHaveMinimumSize() {
        let bounds = Annotation.computeTextBounds(text: "i", fontSize: 10, origin: CGPoint(x: 5, y: 6))
        #expect(bounds.origin == CGPoint(x: 5, y: 6))
        #expect(bounds.width >= 50)
        #expect(bounds.height >= 12)
    }
}
