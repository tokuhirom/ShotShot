import AppKit
import CoreGraphics
import Testing
@testable import ShotShot

struct AnnotationRendererTests {
    /// A 40x30 image, half transparent: left half opaque blue, right half clear.
    private static func makeImage() -> CGImage {
        let context = CGContext(
            data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
        return context.makeImage()!
    }

    /// RGBA of a pixel, top-left origin.
    private static func pixel(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
        let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let data = context.data!.assumingMemoryBound(to: UInt8.self)
        let offset = y * image.width * 4 + x * 4
        return Array(UnsafeBufferPointer(start: data + offset, count: 4))
    }

    @Test func withoutExpansionTheImageKeepsItsSizeAndTransparency() throws {
        let rendered = try #require(AnnotationRenderer.render(
            Self.makeImage(), annotations: [], canvasSize: CGSize(width: 40, height: 30), offset: .zero, scaleFactor: 1
        ))

        #expect(rendered.width == 40 && rendered.height == 30)
        #expect(Self.pixel(rendered, x: 5, y: 15)[2] > 200)   // blue half
        #expect(Self.pixel(rendered, x: 35, y: 15)[3] == 0)   // clear half stays clear
    }

    @Test func expandedCanvasIsWhiteAroundTheOffsetImage() throws {
        let rendered = try #require(AnnotationRenderer.render(
            Self.makeImage(), annotations: [], canvasSize: CGSize(width: 60, height: 50), offset: CGPoint(x: 10, y: 20), scaleFactor: 1
        ))

        #expect(rendered.width == 60 && rendered.height == 50)
        #expect(Self.pixel(rendered, x: 2, y: 2) == [255, 255, 255, 255])  // white margin
        #expect(Self.pixel(rendered, x: 15, y: 30)[2] > 200)               // image moved by the offset
        #expect(Self.pixel(rendered, x: 5, y: 30) == [255, 255, 255, 255]) // left of the image
    }

    @Test func annotationsAreShiftedByTheOffset() throws {
        let annotation = Annotation(type: .highlight, startPoint: CGPoint(x: -8, y: -18), endPoint: CGPoint(x: -2, y: -12), color: .red)
        let rendered = try #require(AnnotationRenderer.render(
            Self.makeImage(), annotations: [annotation], canvasSize: CGSize(width: 60, height: 50), offset: CGPoint(x: 10, y: 20), scaleFactor: 1
        ))

        // The highlight sits at (2...8, 2...8) on the canvas, tinting white towards red.
        let tinted = Self.pixel(rendered, x: 5, y: 5)
        #expect(tinted[0] > 200 && tinted[1] < 200)
    }
}

struct AnnotationHitTestingTests {
    @Test func segmentsAreHitNearTheLineOnly() {
        let line = Annotation(type: .arrow, startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 100, y: 0))
        #expect(line.contains(CGPoint(x: 50, y: 10)))
        #expect(!line.contains(CGPoint(x: 50, y: 30)))
        #expect(!line.contains(CGPoint(x: 130, y: 0)))
    }

    @Test func shapesAreHitInsideTheirRectangleWithAMargin() {
        let rectangle = Annotation(type: .ellipse, startPoint: CGPoint(x: 80, y: 60), endPoint: CGPoint(x: 20, y: 20))
        #expect(rectangle.contains(CGPoint(x: 50, y: 40)))
        #expect(rectangle.contains(CGPoint(x: 15, y: 40)))   // within the 10 pt margin
        #expect(!rectangle.contains(CGPoint(x: 5, y: 40)))
    }

    @Test func stepMarkersAreHitInsideTheirCircle() {
        let marker = Annotation(type: .stepMarker, startPoint: CGPoint(x: 50, y: 50), endPoint: CGPoint(x: 50, y: 50), fontSize: 20, stepNumber: 1)
        #expect(marker.contains(CGPoint(x: 60, y: 50)))
        #expect(!marker.contains(CGPoint(x: 80, y: 50)))
    }
}
