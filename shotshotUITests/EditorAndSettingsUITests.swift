import XCTest

/// UI smoke tests. They run on CI (GitHub-hosted runners have UI automation enabled).
/// Locally, macOS asks to enable Automation Mode the first time.
@MainActor
final class EditorAndSettingsUITests: XCTestCase {
    private func launch(_ arguments: [String]) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    func testEditorOpensWithAllTools() {
        let app = launch(["--ui-test-open-editor"])
        defer { app.terminate() }

        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10), "editor window should open")
        for tool in ["select", "crop", "arrow", "rectangle", "text", "mosaic"] {
            XCTAssertTrue(window.buttons["tool.\(tool)"].exists, "tool button \(tool) should exist")
        }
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
}
