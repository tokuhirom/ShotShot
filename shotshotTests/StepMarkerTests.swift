import AppKit
import CoreGraphics
import Testing
@testable import ShotShot

@MainActor
struct StepMarkerTests {
    private func makeViewModel() -> EditorViewModel {
        let viewModel = EditorViewModel(screenshot: Screenshot(image: NSImage(size: NSSize(width: 200, height: 200))))
        viewModel.selectedTool = .stepMarker
        return viewModel
    }

    private func place(_ viewModel: EditorViewModel, at point: CGPoint) {
        viewModel.startAnnotation(at: point)
        viewModel.updateAnnotation(to: point)
        viewModel.finishAnnotation(at: point)
    }

    @Test func markersAreNumberedSequentially() {
        let viewModel = makeViewModel()
        place(viewModel, at: CGPoint(x: 20, y: 20))
        place(viewModel, at: CGPoint(x: 60, y: 20))
        place(viewModel, at: CGPoint(x: 100, y: 20))

        #expect(viewModel.annotations.map(\.stepNumber) == [1, 2, 3])
    }

    @Test func numberingContinuesFromHighestRemainingMarker() {
        let viewModel = makeViewModel()
        place(viewModel, at: CGPoint(x: 20, y: 20))
        place(viewModel, at: CGPoint(x: 60, y: 20))
        viewModel.deleteAnnotation(id: viewModel.annotations[0].id)

        place(viewModel, at: CGPoint(x: 100, y: 20))

        #expect(viewModel.annotations.map(\.stepNumber) == [2, 3])
    }

    @Test func markerFollowsTheCursorWhilePlacing() {
        let viewModel = makeViewModel()
        viewModel.startAnnotation(at: CGPoint(x: 10, y: 10))
        viewModel.updateAnnotation(to: CGPoint(x: 50, y: 70))
        viewModel.finishAnnotation(at: CGPoint(x: 50, y: 70))

        let marker = viewModel.annotations[0]
        #expect(marker.startPoint == CGPoint(x: 50, y: 70))
        #expect(marker.endPoint == CGPoint(x: 50, y: 70))
    }

    @Test func hitTestUsesTheCircle() {
        let viewModel = makeViewModel()
        viewModel.fontSize = 32  // radius 19.2
        place(viewModel, at: CGPoint(x: 100, y: 100))

        #expect(viewModel.hitTest(at: CGPoint(x: 110, y: 110)) != nil)
        #expect(viewModel.hitTest(at: CGPoint(x: 140, y: 140)) == nil)
    }

    @Test func boundsAreCenteredOnThePoint() {
        let marker = Annotation(type: .stepMarker, startPoint: CGPoint(x: 50, y: 50), endPoint: CGPoint(x: 50, y: 50), fontSize: 20, stepNumber: 1)
        let radius = Annotation.stepMarkerRadius(fontSize: 20)
        #expect(marker.bounds() == CGRect(x: 50 - radius, y: 50 - radius, width: radius * 2, height: radius * 2))
    }

    @Test func renderingDrawsFilledCircleWithWhiteBorderAndNumber() {
        let size = 100
        let context = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let marker = Annotation(
            type: .stepMarker, startPoint: CGPoint(x: 50, y: 50), endPoint: CGPoint(x: 50, y: 50),
            color: .red, fontSize: 64, stepNumber: 1
        )

        StepMarkerTool.draw(marker, in: context, imageSize: CGSize(width: size, height: size))

        let data = context.data!.assumingMemoryBound(to: UInt8.self)
        struct RGB {
            let red: UInt8
            let green: UInt8
            let blue: UInt8
            var isRed: Bool { red > 200 && green < 80 && blue < 80 }
            var isWhite: Bool { red > 220 && green > 220 && blue > 220 }
            var isBlack: Bool { red < 20 && green < 20 && blue < 20 }
        }
        func rgb(_ x: Int, _ y: Int) -> RGB {
            let offset = y * context.bytesPerRow + x * 4
            return RGB(red: data[offset], green: data[offset + 1], blue: data[offset + 2])
        }

        let radius = Int(Annotation.stepMarkerRadius(fontSize: 64))  // 38
        #expect(rgb(50 - radius + 12, 50).isRed)         // filled interior, left of the number
        #expect(rgb(50 - radius + 1, 50).isWhite)        // white border on the left edge
        #expect(rgb(2, 2).isBlack)                       // outside the circle
        var whiteNearCenter = 0
        for y in 40..<60 {
            for x in 44..<56 where rgb(x, y).isWhite {
                whiteNearCenter += 1
            }
        }
        #expect(whiteNearCenter > 10, "the number should be drawn in white near the center")
    }
}
