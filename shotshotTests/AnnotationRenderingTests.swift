import AppKit
import CoreGraphics
import Testing
@testable import ShotShot

/// An offscreen RGBA canvas. Pixel lookups use top-left image coordinates,
/// matching annotation coordinates.
private final class Canvas {
    let width: Int
    let height: Int
    let context: CGContext

    init(width: Int, height: Int, fill: CGColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)) {
        self.width = width
        self.height = height
        context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(fill)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }

    var size: CGSize { CGSize(width: width, height: height) }

    struct RGB: Equatable {
        let red: UInt8
        let green: UInt8
        let blue: UInt8

        var isBlack: Bool { red < 20 && green < 20 && blue < 20 }
        var isWhite: Bool { red > 235 && green > 235 && blue > 235 }
        var isRed: Bool { red > 200 && green < 80 && blue < 80 }
    }

    func pixel(x: Int, y: Int) -> RGB {
        let data = context.data!.assumingMemoryBound(to: UInt8.self)
        let offset = y * context.bytesPerRow + x * 4
        return RGB(red: data[offset], green: data[offset + 1], blue: data[offset + 2])
    }

    func countPixels(in rect: CGRect, where predicate: (RGB) -> Bool) -> Int {
        var count = 0
        for y in Int(rect.minY)..<Int(rect.maxY) {
            for x in Int(rect.minX)..<Int(rect.maxX) where predicate(pixel(x: x, y: y)) {
                count += 1
            }
        }
        return count
    }

    /// Fills the canvas with a deterministic pattern of 1-pixel stripes of varying color.
    func fillWithStripes() {
        for x in 0..<width {
            let value = CGFloat((x * 37) % 256) / 255
            context.setFillColor(CGColor(red: value, green: 1 - value, blue: 0.5, alpha: 1))
            context.fill(CGRect(x: x, y: 0, width: 1, height: height))
        }
    }
}

struct AnnotationRenderingTests {
    @Test func rectangleStrokesColorOnEdgeWithWhiteOutlineAndEmptyInside() {
        let canvas = Canvas(width: 100, height: 100)
        let annotation = Annotation(
            type: .rectangle,
            startPoint: CGPoint(x: 20, y: 20),
            endPoint: CGPoint(x: 80, y: 60),
            color: .red,
            lineWidth: 4
        )

        RectangleTool.draw(annotation, in: canvas.context, imageSize: canvas.size)

        #expect(canvas.pixel(x: 50, y: 20).isRed)    // top edge
        #expect(canvas.pixel(x: 20, y: 40).isRed)    // left edge
        #expect(canvas.pixel(x: 50, y: 17).isWhite)  // outline just outside the colored stroke
        #expect(canvas.pixel(x: 50, y: 40).isBlack)  // inside stays untouched
        #expect(canvas.pixel(x: 5, y: 5).isBlack)    // far outside stays untouched
    }

    @Test func rectangleIsScaledForRetina() {
        let canvas = Canvas(width: 200, height: 200)
        let annotation = Annotation(
            type: .rectangle,
            startPoint: CGPoint(x: 20, y: 20),
            endPoint: CGPoint(x: 80, y: 60),
            color: .red,
            lineWidth: 4
        )

        RectangleTool.draw(annotation, in: canvas.context, imageSize: canvas.size, scaleFactor: 2)

        #expect(canvas.pixel(x: 100, y: 40).isRed)   // top edge at 2x
        #expect(canvas.pixel(x: 40, y: 80).isRed)    // left edge at 2x
        #expect(canvas.pixel(x: 100, y: 80).isBlack)
    }

    @Test func tinyRectangleDrawsNothing() {
        let canvas = Canvas(width: 50, height: 50)
        let annotation = Annotation(
            type: .rectangle,
            startPoint: CGPoint(x: 20, y: 20),
            endPoint: CGPoint(x: 21, y: 21),
            color: .red
        )

        RectangleTool.draw(annotation, in: canvas.context, imageSize: canvas.size)

        #expect(canvas.countPixels(in: CGRect(x: 0, y: 0, width: 50, height: 50)) { !$0.isBlack } == 0)
    }

    @Test func arrowDrawsAlongItsPathOnly() {
        let canvas = Canvas(width: 100, height: 100)
        let annotation = Annotation(
            type: .arrow,
            startPoint: CGPoint(x: 10, y: 50),
            endPoint: CGPoint(x: 90, y: 50),
            color: .red,
            lineWidth: 4
        )

        ArrowTool.draw(annotation, in: canvas.context, imageSize: canvas.size)

        #expect(canvas.pixel(x: 75, y: 50).isRed)    // arrowhead body
        #expect(canvas.pixel(x: 50, y: 10).isBlack)  // well above the arrow
        #expect(canvas.pixel(x: 50, y: 90).isBlack)  // well below the arrow
    }

    @Test func textDrawsInsideItsBounds() {
        let canvas = Canvas(width: 200, height: 100)
        let annotation = Annotation(
            type: .text,
            startPoint: CGPoint(x: 10, y: 10),
            endPoint: CGPoint(x: 10, y: 10),
            color: .red,
            text: "Hello",
            fontSize: 32
        )

        TextTool.draw(annotation, in: canvas.context, imageSize: canvas.size)

        // endPoint is the top-left of the text, matching the editor preview.
        let bounds = annotation.bounds()
        #expect(canvas.countPixels(in: bounds) { $0.isRed } > 50)
        let above = CGRect(x: 0, y: 0, width: 200, height: bounds.minY - 4)
        #expect(canvas.countPixels(in: above) { !$0.isBlack } == 0)
        #expect(canvas.pixel(x: 190, y: 90).isBlack)
    }

    @Test(arguments: [MosaicType.pixelateFine, .pixelateCoarse, .blur])
    func mosaicChangesOnlyItsRegion(type: MosaicType) {
        let canvas = Canvas(width: 120, height: 120)
        canvas.fillWithStripes()
        let original = Canvas(width: 120, height: 120)
        original.fillWithStripes()
        let region = CGRect(x: 20, y: 20, width: 60, height: 60)
        let annotation = Annotation(
            type: .mosaic,
            startPoint: region.origin,
            endPoint: CGPoint(x: region.maxX, y: region.maxY),
            mosaicType: type
        )

        MosaicTool.draw(annotation, in: canvas.context, imageSize: canvas.size)

        let changedInside = canvas.countPixels(in: region.insetBy(dx: 5, dy: 5)) { _ in true }
            - countMatching(canvas, original, in: region.insetBy(dx: 5, dy: 5))
        #expect(changedInside > 100, "mosaic should alter the stripes inside the region")

        let outside = CGRect(x: 90, y: 0, width: 30, height: 120)
        #expect(countMatching(canvas, original, in: outside) == Int(outside.width * outside.height))
    }

    private func countMatching(_ lhs: Canvas, _ rhs: Canvas, in rect: CGRect) -> Int {
        var count = 0
        for y in Int(rect.minY)..<Int(rect.maxY) {
            for x in Int(rect.minX)..<Int(rect.maxX) where lhs.pixel(x: x, y: y) == rhs.pixel(x: x, y: y) {
                count += 1
            }
        }
        return count
    }
}

struct ShapeRenderingTests {
    @Test func lineDrawsBetweenItsEndsOnly() {
        let canvas = Canvas(width: 100, height: 100)
        let annotation = Annotation(type: .line, startPoint: CGPoint(x: 10, y: 50), endPoint: CGPoint(x: 90, y: 50), color: .red, lineWidth: 4)

        ShapeTool.draw(annotation, in: canvas.context, imageSize: canvas.size)

        #expect(canvas.pixel(x: 50, y: 50).isRed)
        #expect(canvas.pixel(x: 50, y: 46).isWhite)   // outline
        #expect(canvas.pixel(x: 50, y: 30).isBlack)
        #expect(canvas.pixel(x: 97, y: 50).isBlack)   // past the end: no arrowhead, no overshoot
    }

    @Test func ellipseStrokesItsOutlineAndLeavesCornersAndCenterEmpty() {
        let canvas = Canvas(width: 100, height: 100)
        let annotation = Annotation(type: .ellipse, startPoint: CGPoint(x: 10, y: 20), endPoint: CGPoint(x: 90, y: 80), color: .red, lineWidth: 4)

        ShapeTool.draw(annotation, in: canvas.context, imageSize: canvas.size)

        #expect(canvas.pixel(x: 50, y: 20).isRed)     // top of the ellipse
        #expect(canvas.pixel(x: 10, y: 50).isRed)     // left of the ellipse
        #expect(canvas.pixel(x: 50, y: 50).isBlack)   // center
        #expect(canvas.pixel(x: 12, y: 22).isBlack)   // bounding-box corner is outside the ellipse
    }

    @Test func highlightTintsItsAreaAndKeepsTheContentVisible() {
        let canvas = Canvas(width: 100, height: 100, fill: CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        canvas.context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        canvas.context.fill(CGRect(x: 40, y: 0, width: 4, height: 100))  // dark "text" under the highlight
        let annotation = Annotation(
            type: .highlight, startPoint: CGPoint(x: 20, y: 20), endPoint: CGPoint(x: 80, y: 60),
            color: NSColor(srgbRed: 1, green: 1, blue: 0, alpha: 1)
        )

        ShapeTool.draw(annotation, in: canvas.context, imageSize: canvas.size)

        let tinted = canvas.pixel(x: 60, y: 40)
        #expect(tinted.red > 235 && tinted.green > 235 && tinted.blue < 200, "white turns yellowish, got \(tinted)")
        #expect(canvas.pixel(x: 41, y: 40).isBlack, "multiply keeps dark content dark")
        #expect(canvas.pixel(x: 60, y: 10).isWhite, "outside the highlight is untouched")
    }

    @Test(arguments: [AnnotationType.line, .ellipse, .highlight])
    func tinyShapesDrawNothing(type: AnnotationType) {
        let canvas = Canvas(width: 50, height: 50)
        let annotation = Annotation(type: type, startPoint: CGPoint(x: 20, y: 20), endPoint: CGPoint(x: 21, y: 21), color: .red)

        ShapeTool.draw(annotation, in: canvas.context, imageSize: canvas.size)

        #expect(canvas.countPixels(in: CGRect(x: 0, y: 0, width: 50, height: 50)) { !$0.isBlack } == 0)
    }
}
