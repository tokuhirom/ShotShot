import XCTest

/// UI smoke tests. They run on CI (GitHub-hosted runners have UI automation enabled).
/// Locally, macOS asks to enable Automation Mode the first time.
@MainActor
final class EditorAndSettingsUITests: XCTestCase {
    private func launch(_ arguments: [String], settings: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        // Separate, freshly cleared settings and a fixed language for stable labels. `settings`
        // overrides some (`-key value`, the argument domain).
        app.launchArguments = ["--ui-testing", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + settings + arguments
        app.launch()
        return app
    }

    func testEditorOpensWithAllTools() {
        let app = launch(["--ui-test-open-editor"])
        defer { app.terminate() }

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10), "editor window should open")
        for tool in ["select", "crop", "arrow", "rectangle", "ellipse", "line", "highlight", "text", "mosaic", "stepMarker"] {
            XCTAssertTrue(window.buttons["tool.\(tool)"].exists, "tool button \(tool) should exist")
        }
        XCTAssertTrue(window.buttons["editor.saveAs"].exists, "Save As button should be visible")
        XCTAssertTrue(window.buttons["editor.done"].exists, "Done button should be visible")
        // Done copies the image by default, so there is no separate Copy button.
        XCTAssertFalse(window.buttons["editor.copy"].exists, "Copy button should be hidden while Done copies")
    }

    func testCopyButtonShowsWhenDoneDoesNotCopy() {
        let app = launch(["--ui-test-open-editor"], settings: ["-copyToClipboard", "<false/>"])
        defer { app.terminate() }

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10), "editor window should open")
        XCTAssertTrue(window.buttons["editor.copy"].exists, "Copy button should be visible")
    }

    func testSelectingAToolMarksItSelected() {
        let app = launch(["--ui-test-open-editor"])
        defer { app.terminate() }

        let arrow = app.windows.firstMatch.buttons["tool.arrow"]
        XCTAssertTrue(arrow.waitForExistence(timeout: 10))
        arrow.click()

        XCTAssertTrue(arrow.isSelected, "clicked tool should be selected")
        XCTAssertFalse(app.windows.firstMatch.buttons["tool.rectangle"].isSelected)
    }

    func testSettingsOpensWithGeneralAndShortcutsTabs() {
        let app = launch(["--ui-test-open-settings"])
        defer { app.terminate() }

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10), "settings window should open")
        XCTAssertTrue(window.checkBoxes.count >= 2, "general tab should show its toggles")
    }

    func testImageFormatControls() {
        let app = launch(["--ui-test-open-settings"])
        defer { app.terminate() }

        let window = app.windows.firstMatch
        let format = window.popUpButtons["settings.imageFormat"]
        XCTAssertTrue(format.waitForExistence(timeout: 10))
        XCTAssertFalse(window.sliders["settings.imageQuality"].exists, "PNG has no quality setting")
        XCTAssertTrue(window.popUpButtons["settings.gifFrameRate"].exists)
        XCTAssertTrue(window.popUpButtons["settings.gifMaxWidth"].exists)
        XCTAssertTrue(window.staticTexts["settings.version"].exists)

        format.click()
        app.menuItems["JPEG"].click()
        XCTAssertTrue(window.sliders["settings.imageQuality"].waitForExistence(timeout: 5), "JPEG shows the quality slider")

        let template = window.textFields["settings.filenameTemplate"]
        template.click()
        template.typeKey("a", modifierFlags: .command)
        template.typeText("bug-{date}")

        // macOS exposes a SwiftUI Text's string as its value rather than its label.
        let preview = window.staticTexts["settings.filenamePreview"]
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value BEGINSWITH 'bug-20' AND value ENDSWITH '.jpg'"),
            object: preview
        )
        let result = XCTWaiter().wait(for: [expectation], timeout: 5)
        XCTAssertEqual(result, .completed, "preview value: \(String(describing: preview.value)), label: \(preview.label)")
    }
}
