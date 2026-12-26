import AppKit
import Testing
@testable import ShotShot

struct UndoHistoryTests {
    @Test func undoAndRedoWalkThroughStates() {
        var history = UndoHistory<Int>(capacity: 10)
        history.record(1)   // state before changing 1 -> 2
        history.record(2)   // state before changing 2 -> 3

        #expect(history.undo(from: 3) == 2)
        #expect(history.undo(from: 2) == 1)
        #expect(history.undo(from: 1) == nil)
        #expect(history.redo(from: 1) == 2)
        #expect(history.redo(from: 2) == 3)
        #expect(history.redo(from: 3) == nil)
    }

    @Test func recordingDiscardsRedo() {
        var history = UndoHistory<Int>(capacity: 10)
        history.record(1)
        _ = history.undo(from: 2)
        #expect(history.canRedo)

        history.record(1)

        #expect(!history.canRedo)
    }

    @Test func oldestStatesAreDroppedBeyondCapacity() {
        var history = UndoHistory<Int>(capacity: 3)
        for state in 1...5 {
            history.record(state)
        }

        #expect(history.undoStates == [3, 4, 5])
    }

    @Test func redoAlsoRespectsCapacity() {
        var history = UndoHistory<Int>(capacity: 2)
        history.record(1)
        history.record(2)
        _ = history.undo(from: 3)
        history.record(9)  // undo stack: 1, 9 (full)
        _ = history.undo(from: 10)
        #expect(history.redo(from: 9) == 10)
        #expect(history.undoStates.count == 2)
    }
}

@MainActor
struct CropUndoTests {
    private func makeViewModel() -> EditorViewModel {
        let image = NSImage(size: NSSize(width: 100, height: 100), flipped: false) { rect in
            NSColor.systemTeal.setFill()
            rect.fill()
            return true
        }
        // Force a bitmap so the screenshot has a CGImage
        let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
        let bitmapImage = NSImage(size: image.size)
        bitmapImage.addRepresentation(bitmap)
        return EditorViewModel(screenshot: Screenshot(image: bitmapImage))
    }

    @Test func successfulCropCanBeUndone() {
        let viewModel = makeViewModel()
        viewModel.cropRect = CGRect(x: 10, y: 10, width: 50, height: 40)

        viewModel.applyCrop()

        #expect(viewModel.screenshot.image.size == NSSize(width: 50, height: 40))
        viewModel.undo()
        #expect(viewModel.screenshot.image.size == NSSize(width: 100, height: 100))
    }

    @Test func failedCropKeepsUndoAndRedoHistory() {
        let viewModel = makeViewModel()
        viewModel.saveStateForUndo()
        viewModel.annotations.append(Annotation(type: .rectangle, startPoint: .zero, endPoint: CGPoint(x: 10, y: 10)))
        viewModel.undo()
        #expect(viewModel.canRedo)

        // Mostly outside the image: clamped to 5x5, which is too small
        viewModel.cropRect = CGRect(x: 95, y: 95, width: 20, height: 20)
        viewModel.applyCrop()

        #expect(viewModel.screenshot.image.size == NSSize(width: 100, height: 100))
        #expect(viewModel.canRedo, "a failed crop must not discard redo")
        #expect(!viewModel.canUndo)
    }
}
