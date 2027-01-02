import XCTest

/// Drives the editor canvas with real mouse drags and clicks, then checks the result through the
/// DEBUG-only `editor.canvas` probe, whose label summarizes the editor state, for example
/// `annotations=1;types=rectangle;...;selected=0;selectedPoints=50,50,150,120;...;canUndo=1;canRedo=0`.
/// Points are in image coordinates. The generated sample image is 400x300 and is shown at 100%
/// in the default 800x600 window, but the tests aim through the probe's frame, so they do not
/// depend on the display scale.
@MainActor
final class EditorInteractionUITests: XCTestCase {
    private struct Editor {
        let app: XCUIApplication
        let window: XCUIElement
        let canvas: XCUIElement
    }

    private func openEditor() -> Editor {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-testing", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "--ui-test-open-editor"
        ]
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10), "editor window should open")
        let canvas = window.descendants(matching: .any)["editor.canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10), "the UI test canvas probe should exist")
        let editor = Editor(app: app, window: window, canvas: canvas)
        expectState(editor, ["annotations": "0", "image": "400x300", "canvas": "400x300", "canUndo": "0"])
        return editor
    }

    // MARK: - Helpers

    private func summaryText(_ editor: Editor) -> String {
        editor.canvas.label
    }

    private func state(_ editor: Editor) -> [String: String] {
        let summary = summaryText(editor)
        var result: [String: String] = [:]
        for field in summary.split(separator: ";") {
            let parts = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            result[String(parts[0])] = String(parts[1])
        }
        return result
    }

    /// Waits until every expected field has the given value.
    private func expectState(
        _ editor: Editor,
        _ expected: [String: String],
        timeout: TimeInterval = 5,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        var current = state(editor)
        while Date() < deadline {
            current = state(editor)
            if expected.allSatisfy({ current[$0.key] == $0.value }) { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        let mismatches = expected
            .filter { current[$0.key] != $0.value }
            .map { "\($0.key): expected \($0.value), got \(current[$0.key] ?? "nil")" }
            .sorted()
            .joined(separator: "; ")
        XCTFail("editor state mismatch: \(mismatches)\nfull state: \(summaryText(editor)), canvas frame: \(editor.canvas.frame)", file: file, line: line)
    }

    /// Checks a `x1,y1,x2,y2` field against expected points, allowing a small rounding error
    /// from the conversion between screen and image coordinates.
    private func expectPoints(
        _ editor: Editor,
        _ key: String,
        _ expected: [Int],
        tolerance: Int = 3,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let deadline = Date().addingTimeInterval(5)
        var actual: [Int] = []
        while Date() < deadline {
            actual = (state(editor)[key] ?? "").split(separator: ",").compactMap { Int($0) }
            if actual.count == expected.count, zip(actual, expected).allSatisfy({ abs($0 - $1) <= tolerance }) {
                return
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTFail("\(key): expected \(expected), got \(actual)\nfull state: \(summaryText(editor))", file: file, line: line)
    }

    /// A screen coordinate for a point in image coordinates. Only valid while the canvas is not
    /// expanded beyond the image (the canvas size equals the image size).
    private func point(_ editor: Editor, _ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        let canvasSize = (state(editor)["canvas"] ?? "400x300").split(separator: "x").compactMap { Double($0) }
        let width = canvasSize.count == 2 ? canvasSize[0] : 400
        let height = canvasSize.count == 2 ? canvasSize[1] : 300
        return editor.canvas.coordinate(withNormalizedOffset: CGVector(dx: x / width, dy: y / height))
    }

    private func drag(_ editor: Editor, from start: (CGFloat, CGFloat), to end: (CGFloat, CGFloat)) {
        point(editor, start.0, start.1).click(forDuration: 0.2, thenDragTo: point(editor, end.0, end.1))
    }

    private func click(_ editor: Editor, at location: (CGFloat, CGFloat)) {
        point(editor, location.0, location.1).click()
    }

    private func selectTool(_ editor: Editor, _ name: String) {
        let button = editor.window.buttons["tool.\(name)"]
        button.click()
        expectState(editor, ["tool": name])
    }

    // MARK: - Drawing

    func testDrawingToolsCreateAnnotationsWhereDragged() {
        let editor = openEditor()
        defer { editor.app.terminate() }

        // Separate regions so that no drag starts on an earlier annotation.
        let drags: [(tool: String, type: String, start: (CGFloat, CGFloat), end: (CGFloat, CGFloat))] = [
            ("rectangle", "rectangle", (30, 30), (120, 100)),
            ("arrow", "arrow", (160, 40), (250, 100)),
            ("line", "line", (280, 40), (370, 100)),
            ("ellipse", "ellipse", (30, 170), (120, 260)),
            ("highlight", "highlight", (160, 170), (250, 260)),
            ("mosaic", "mosaic", (280, 170), (370, 260))
        ]
        var types: [String] = []
        for (index, item) in drags.enumerated() {
            selectTool(editor, item.tool)
            drag(editor, from: item.start, to: item.end)
            types.append(item.type)
            expectState(editor, [
                "annotations": "\(index + 1)",
                "types": types.joined(separator: ","),
                "selected": "none",
                "canUndo": "1",
                "canRedo": "0"
            ])
            expectPoints(editor, "lastPoints", [Int(item.start.0), Int(item.start.1), Int(item.end.0), Int(item.end.1)])
        }
        // Drawing inside the image never expands the canvas.
        expectState(editor, ["canvas": "400x300", "image": "400x300"])
    }

    func testStepMarkersAreNumberedAndClickingOneSelectsIt() {
        let editor = openEditor()
        defer { editor.app.terminate() }

        selectTool(editor, "stepMarker")
        click(editor, at: (80, 80))
        expectState(editor, ["annotations": "1", "types": "stepMarker", "steps": "1"])
        expectPoints(editor, "lastPoints", [80, 80, 80, 80])

        click(editor, at: (250, 150))
        expectState(editor, ["annotations": "2", "steps": "1,2"])
        expectPoints(editor, "lastPoints", [250, 150, 250, 150])

        // Clicking an existing annotation with a drawing tool selects it and switches to Select.
        click(editor, at: (80, 80))
        expectState(editor, ["annotations": "2", "selected": "0", "tool": "select"])

        // Dragging a selected step marker moves it.
        drag(editor, from: (80, 80), to: (120, 200))
        expectState(editor, ["annotations": "2", "selected": "0"])
        expectPoints(editor, "selectedPoints", [120, 200, 120, 200])
    }

    func testTextAnnotationIsCreatedAndEditedByDoubleClick() {
        let editor = openEditor()
        defer { editor.app.terminate() }

        selectTool(editor, "text")
        click(editor, at: (60, 60))
        // The text view takes focus asynchronously after it appears.
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        editor.app.typeText("Hello")
        // Switching tools commits the text.
        selectTool(editor, "select")
        expectState(editor, ["annotations": "1", "types": "text", "texts": "Hello"])
        expectPoints(editor, "lastPoints", [60, 60, 60, 60], tolerance: 4)

        // Double-clicking the text with the Select tool edits it in place.
        point(editor, 75, 70).doubleClick()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        editor.app.typeKey("a", modifierFlags: .command)
        editor.app.typeText("Edited")
        // Clicking elsewhere on the canvas commits the edit.
        click(editor, at: (300, 250))
        expectState(editor, ["annotations": "1", "texts": "Edited"])

        // Undo restores the previous text.
        editor.app.typeKey("z", modifierFlags: .command)
        expectState(editor, ["annotations": "1", "texts": "Hello"])
    }

    func testEscapeCommitsTheText() {
        let editor = openEditor()
        defer { editor.app.terminate() }

        selectTool(editor, "text")
        click(editor, at: (60, 60))
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        editor.app.typeText("a")
        editor.app.typeKey(.delete, modifierFlags: [])
        editor.app.typeText("Esc")
        editor.app.typeKey(.escape, modifierFlags: [])
        expectState(editor, ["annotations": "1", "types": "text", "texts": "Esc"])

        // The next click starts a new text instead of committing the first one.
        click(editor, at: (60, 160))
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        editor.app.typeText("Two")
        editor.app.typeKey(.escape, modifierFlags: [])
        expectState(editor, ["annotations": "2", "texts": "Esc,Two"])
    }

    // MARK: - Select, move, resize, delete, undo/redo

    func testMoveResizeDeleteAndUndoRedoOfARectangle() {
        let editor = openEditor()
        defer { editor.app.terminate() }

        selectTool(editor, "rectangle")
        drag(editor, from: (100, 100), to: (200, 180))
        expectState(editor, ["annotations": "1", "types": "rectangle"])
        expectPoints(editor, "lastPoints", [100, 100, 200, 180])

        // Move: drag from inside the rectangle with the Select tool.
        selectTool(editor, "select")
        drag(editor, from: (150, 140), to: (190, 170))
        expectState(editor, ["selected": "0"])
        expectPoints(editor, "selectedPoints", [140, 130, 240, 210])

        // Resize: drag the end-point (bottom-right) handle.
        drag(editor, from: (240, 210), to: (280, 250))
        expectState(editor, ["selected": "0"])
        expectPoints(editor, "selectedPoints", [140, 130, 280, 250])

        // Resize from the opposite corner (start-point handle).
        drag(editor, from: (140, 130), to: (120, 110))
        expectPoints(editor, "selectedPoints", [120, 110, 280, 250])

        // Clicking empty space deselects.
        click(editor, at: (40, 270))
        expectState(editor, ["selected": "none", "annotations": "1"])

        // Select again and delete with the Delete key.
        click(editor, at: (200, 180))
        expectState(editor, ["selected": "0"])
        editor.app.typeKey(.delete, modifierFlags: [])
        expectState(editor, ["annotations": "0", "selected": "none", "canUndo": "1"])

        // Undo with ⌘Z, step by step.
        editor.app.typeKey("z", modifierFlags: .command)
        expectState(editor, ["annotations": "1", "canRedo": "1"])
        expectPoints(editor, "lastPoints", [120, 110, 280, 250])

        // The click that selected it again recorded a state too (Select records on mouse down).
        editor.app.typeKey("z", modifierFlags: .command)
        expectPoints(editor, "lastPoints", [120, 110, 280, 250])
        editor.app.typeKey("z", modifierFlags: .command)
        expectPoints(editor, "lastPoints", [140, 130, 280, 250])
        editor.app.typeKey("z", modifierFlags: .command)
        expectPoints(editor, "lastPoints", [140, 130, 240, 210])
        editor.app.typeKey("z", modifierFlags: .command)
        expectPoints(editor, "lastPoints", [100, 100, 200, 180])
        editor.app.typeKey("z", modifierFlags: .command)
        expectState(editor, ["annotations": "0", "canUndo": "0", "canRedo": "1"])

        // Redo with ⇧⌘Z and with the toolbar button.
        editor.app.typeKey("z", modifierFlags: [.command, .shift])
        expectState(editor, ["annotations": "1", "canUndo": "1"])
        expectPoints(editor, "lastPoints", [100, 100, 200, 180])
        editor.window.buttons["editor.redo"].click()
        expectPoints(editor, "lastPoints", [140, 130, 240, 210])

        // Undo with the toolbar button.
        editor.window.buttons["editor.undo"].click()
        expectPoints(editor, "lastPoints", [100, 100, 200, 180])

        // A new change discards the redo history.
        selectTool(editor, "line")
        drag(editor, from: (40, 250), to: (120, 280))
        expectState(editor, ["annotations": "2", "types": "rectangle,line", "canRedo": "0"])
    }

    func testArrowEndpointsCanBeDraggedAndClearRemovesEverything() {
        let editor = openEditor()
        defer { editor.app.terminate() }

        selectTool(editor, "arrow")
        drag(editor, from: (80, 200), to: (220, 100))
        expectState(editor, ["annotations": "1", "types": "arrow"])
        expectPoints(editor, "lastPoints", [80, 200, 220, 100])

        // Click on the shaft to select, then drag the arrow head.
        selectTool(editor, "select")
        click(editor, at: (150, 150))
        expectState(editor, ["selected": "0"])
        drag(editor, from: (220, 100), to: (320, 60))
        expectPoints(editor, "selectedPoints", [80, 200, 320, 60])

        // Drag the tail.
        drag(editor, from: (80, 200), to: (60, 260))
        expectPoints(editor, "selectedPoints", [60, 260, 320, 60])

        selectTool(editor, "ellipse")
        drag(editor, from: (250, 180), to: (350, 260))
        expectState(editor, ["annotations": "2"])

        editor.window.buttons["editor.clear"].click()
        expectState(editor, ["annotations": "0", "selected": "none", "canUndo": "1"])
        editor.app.typeKey("z", modifierFlags: .command)
        expectState(editor, ["annotations": "2", "types": "arrow,ellipse"])
    }

    // MARK: - Crop

    func testCropShrinksTheImageAndShiftsAnnotations() {
        let editor = openEditor()
        defer { editor.app.terminate() }

        selectTool(editor, "rectangle")
        drag(editor, from: (100, 100), to: (150, 140))
        expectPoints(editor, "lastPoints", [100, 100, 150, 140])

        // Cancel discards the crop selection.
        selectTool(editor, "crop")
        drag(editor, from: (20, 20), to: (200, 200))
        expectState(editor, ["crop": "1"])
        editor.window.buttons["editor.cancelCrop"].click()
        expectState(editor, ["crop": "0", "image": "400x300"])

        // Apply crops the image and moves annotations into the new coordinates.
        drag(editor, from: (50, 60), to: (250, 210))
        expectState(editor, ["crop": "1"])
        let apply = editor.window.buttons["editor.applyCrop"]
        XCTAssertTrue(apply.waitForExistence(timeout: 5))
        apply.click()
        expectState(editor, ["crop": "0", "image": "200x150", "canvas": "200x150", "annotations": "1"])
        expectPoints(editor, "lastPoints", [50, 40, 100, 80])

        // Undo restores the original image and annotation.
        editor.app.typeKey("z", modifierFlags: .command)
        expectState(editor, ["image": "400x300", "annotations": "1"])
        expectPoints(editor, "lastPoints", [100, 100, 150, 140])
    }
}
