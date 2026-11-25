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

        // Verify sidebar navigation items exist and navigate between sections
        let allItem = window.descendants(matching: .any)["sidebar.all"]
        let conflictsItem = window.descendants(matching: .any)["sidebar.conflicts"]
        let customItem = window.descendants(matching: .any)["sidebar.custom"]
        XCTAssertTrue(allItem.waitForExistence(timeout: 3))
        XCTAssertTrue(conflictsItem.waitForExistence(timeout: 3))
        XCTAssertTrue(customItem.waitForExistence(timeout: 3))

        conflictsItem.click()
        XCTAssertTrue(window.staticTexts["No Shortcut Conflicts"].waitForExistence(timeout: 3))
        allItem.click()

        // Open New Custom Hotkey sheet via toolbar button and cancel it
        let newCustomButton = window.buttons["New Custom Hotkey"]
        XCTAssertTrue(newCustomButton.waitForExistence(timeout: 3))
        newCustomButton.click()
        XCTAssertTrue(window.sheets.firstMatch.waitForExistence(timeout: 3))
        window.sheets.firstMatch.buttons["Cancel"].click()
        XCTAssertTrue(window.sheets.firstMatch.waitForNonExistence(timeout: 3))
    }
}
