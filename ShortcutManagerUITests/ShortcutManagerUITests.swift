import XCTest

final class ShortcutManagerUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testMainWindowNavigationAndNewHotkeySheet() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing"]
        app.launch()

        let window = app.windows["Shortcut Manager"]
        XCTAssertTrue(window.waitForExistence(timeout: 5))

        // Verify sidebar sections exist
        XCTAssertTrue(window.staticTexts["All Shortcuts"].exists)
        XCTAssertTrue(window.staticTexts["Conflicts"].exists)
        XCTAssertTrue(window.staticTexts["Custom Hotkeys"].exists)

        // Open New Custom Hotkey sheet via toolbar button and cancel it
        let newCustomButton = window.buttons["New Custom Hotkey"]
        if newCustomButton.exists {
            newCustomButton.click()
            XCTAssertTrue(window.sheets.firstMatch.waitForExistence(timeout: 3))
            window.sheets.firstMatch.buttons["Cancel"].click()
        }
    }
}
