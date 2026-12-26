import AppKit
import Testing
@testable import ShotShot

@MainActor
struct EditorViewModelUndoTests {
    private func makeViewModel() -> EditorViewModel {
        let image = NSImage(size: NSSize(width: 100, height: 100))
        return EditorViewModel(screenshot: Screenshot(image: image))
    }

    private func makeAnnotation() -> Annotation {
        Annotation(type: .rectangle, startPoint: .zero, endPoint: CGPoint(x: 10, y: 10))
    }

    @Test func initiallyNothingToUndoOrRedo() {
        let viewModel = makeViewModel()
        #expect(!viewModel.canUndo)
        #expect(!viewModel.canRedo)
    }

    @Test func undoRestoresPreviousAnnotations() {
        let viewModel = makeViewModel()
        viewModel.saveStateForUndo()
        viewModel.annotations.append(makeAnnotation())

        viewModel.undo()

        #expect(viewModel.annotations.isEmpty)
        #expect(!viewModel.canUndo)
        #expect(viewModel.canRedo)
    }

    @Test func redoReappliesUndoneChange() {
        let viewModel = makeViewModel()
        let annotation = makeAnnotation()
        viewModel.saveStateForUndo()
        viewModel.annotations.append(annotation)
        viewModel.undo()

        viewModel.redo()

        #expect(viewModel.annotations.map(\.id) == [annotation.id])
        #expect(viewModel.canUndo)
        #expect(!viewModel.canRedo)
    }

    @Test func newChangeClearsRedoStack() {
        let viewModel = makeViewModel()
        viewModel.saveStateForUndo()
        viewModel.annotations.append(makeAnnotation())
        viewModel.undo()
        #expect(viewModel.canRedo)

        viewModel.saveStateForUndo()

        #expect(!viewModel.canRedo)
    }

    @Test func undoClearsSelection() {
        let viewModel = makeViewModel()
        let annotation = makeAnnotation()
        viewModel.saveStateForUndo()
        viewModel.annotations.append(annotation)
        viewModel.selectAnnotation(id: annotation.id)

        viewModel.undo()

        #expect(viewModel.selectedAnnotationId == nil)
    }

    @Test func undoStackIsCappedAndDropsOldestStates() {
        let viewModel = makeViewModel()
        let extra = 5
        for _ in 0..<(EditorViewModel.maxUndoStates + extra) {
            viewModel.saveStateForUndo()
            viewModel.annotations.append(makeAnnotation())
        }

        var undoCount = 0
        while viewModel.canUndo {
            viewModel.undo()
            undoCount += 1
        }

        #expect(undoCount == EditorViewModel.maxUndoStates)
        // The oldest states were dropped, so undo stops after the first `extra` annotations.
        #expect(viewModel.annotations.count == extra)
    }
}
