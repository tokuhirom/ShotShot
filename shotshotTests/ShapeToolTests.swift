import AppKit
import CoreGraphics
import Testing
@testable import ShotShot

@MainActor
struct ShapeToolTests {
    private func makeViewModel() -> EditorViewModel {
        EditorViewModel(screenshot: Screenshot(image: NSImage(size: NSSize(width: 200, height: 200))))
    }

    private func drag(_ viewModel: EditorViewModel, tool: ToolType, from start: CGPoint, to end: CGPoint) {
        viewModel.selectedTool = tool
        viewModel.startAnnotation(at: start)
        viewModel.updateAnnotation(to: end)
        viewModel.finishAnnotation(at: end)
    }

    @Test(arguments: [(ToolType.line, AnnotationType.line), (.ellipse, .ellipse), (.highlight, .highlight)])
    func toolCreatesItsAnnotationType(tool: ToolType, type: AnnotationType) {
        let viewModel = makeViewModel()
        drag(viewModel, tool: tool, from: CGPoint(x: 10, y: 10), to: CGPoint(x: 100, y: 80))

        #expect(viewModel.annotations.map(\.type) == [type])
        #expect(viewModel.annotations.first?.endPoint == CGPoint(x: 100, y: 80))
    }

    @Test func lineIsHitNearItsSegmentOnly() {
        let viewModel = makeViewModel()
        drag(viewModel, tool: .line, from: CGPoint(x: 20, y: 20), to: CGPoint(x: 180, y: 20))

        #expect(viewModel.hitTest(at: CGPoint(x: 100, y: 25)) != nil)
        #expect(viewModel.hitTest(at: CGPoint(x: 100, y: 80)) == nil)
    }

    @Test func ellipseAndHighlightAreHitInsideTheirBounds() {
        let viewModel = makeViewModel()
        drag(viewModel, tool: .ellipse, from: CGPoint(x: 10, y: 10), to: CGPoint(x: 90, y: 90))
        drag(viewModel, tool: .highlight, from: CGPoint(x: 110, y: 110), to: CGPoint(x: 190, y: 190))

        #expect(viewModel.hitTest(at: CGPoint(x: 50, y: 50))?.type == .ellipse)
        #expect(viewModel.hitTest(at: CGPoint(x: 150, y: 150))?.type == .highlight)
        #expect(viewModel.hitTest(at: CGPoint(x: 150, y: 50)) == nil)
    }

    @Test func toolNamesRoundTrip() {
        for tool in ToolType.allCases {
            #expect(ToolType.from(name: tool.name) == tool)
        }
    }
}
