import XCTest

final class ShortcutManagerUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testSidebarNavigationSearchFilteringAndCustomHotkeyCRUD() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()

        let window = app.windows["Shortcut Manager"]
        XCTAssertTrue(window.waitForExistence(timeout: 5))

        // 1. Sidebar switching across Overview sections
        let allItem = window.descendants(matching: .any)["sidebar.all"]
        let conflictsItem = window.descendants(matching: .any)["sidebar.conflicts"]
        let customItem = window.descendants(matching: .any)["sidebar.custom"]
        XCTAssertTrue(allItem.waitForExistence(timeout: 3))
        XCTAssertTrue(conflictsItem.waitForExistence(timeout: 3))
        XCTAssertTrue(customItem.waitForExistence(timeout: 3))

        conflictsItem.click()
        XCTAssertTrue(window.staticTexts["No Shortcut Conflicts"].waitForExistence(timeout: 3))

        customItem.click()
        XCTAssertTrue(window.staticTexts["0 shortcuts"].waitForExistence(timeout: 3))

        allItem.click()
        XCTAssertTrue(window.staticTexts["Lock Screen"].waitForExistence(timeout: 3))

        // 2. Search filtering in main list
        let searchField = window.searchFields.firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 3))
        searchField.click()
        searchField.typeText("Lock Screen")
        XCTAssertTrue(window.staticTexts["1 shortcuts"].waitForExistence(timeout: 3))
        XCTAssertTrue(window.staticTexts["Lock Screen"].exists)

        searchField.typeKey("a", modifierFlags: .command)
        searchField.typeKey(.delete, modifierFlags: [])
        searchField.typeText("zzz_no_match_zzz")
        XCTAssertTrue(window.staticTexts["0 shortcuts"].waitForExistence(timeout: 3))

        searchField.typeKey("a", modifierFlags: .command)
        searchField.typeKey(.delete, modifierFlags: [])
        XCTAssertTrue(window.staticTexts["Lock Screen"].waitForExistence(timeout: 3))

        // 3. New Custom Hotkey sheet: cancel smoke check
        let newCustomButton = window.buttons["New Custom Hotkey"]
        XCTAssertTrue(newCustomButton.waitForExistence(timeout: 3))
        newCustomButton.click()
        let newSheet = window.sheets.firstMatch
        XCTAssertTrue(newSheet.waitForExistence(timeout: 3))
        newSheet.buttons["Cancel"].click()
        XCTAssertTrue(newSheet.waitForNonExistence(timeout: 3))

        // 4. Create, edit, and delete a Custom Hotkey
        newCustomButton.click()
        XCTAssertTrue(newSheet.waitForExistence(timeout: 3))
        let sheetNameField = newSheet.textFields["Name"].exists
            ? newSheet.textFields["Name"]
            : newSheet.textFields.firstMatch
        XCTAssertTrue(sheetNameField.waitForExistence(timeout: 3))
        sheetNameField.click()
        sheetNameField.typeText("UI Test Hotkey")
        let createButton = newSheet.buttons["Create Hotkey"]
        XCTAssertTrue(createButton.isEnabled)
        createButton.click()
        XCTAssertTrue(newSheet.waitForNonExistence(timeout: 3))

        customItem.click()
        XCTAssertTrue(window.staticTexts["1 shortcuts"].waitForExistence(timeout: 3))
        XCTAssertTrue(window.staticTexts["UI Test Hotkey"].waitForExistence(timeout: 3))

        // Edit the custom hotkey name in the detail inspector
        let detailNameField = window.textFields["Name"].exists
            ? window.textFields["Name"]
            : window.textFields.firstMatch
        XCTAssertTrue(detailNameField.waitForExistence(timeout: 3))
        detailNameField.click()
        detailNameField.typeKey("a", modifierFlags: .command)
        detailNameField.typeKey(.delete, modifierFlags: [])
        detailNameField.typeText("Edited UI Hotkey")
        let saveButton = window.buttons["Save Changes"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 3))
        XCTAssertTrue(saveButton.isEnabled)
        saveButton.click()
        XCTAssertTrue(window.staticTexts["Edited UI Hotkey"].waitForExistence(timeout: 3))

        // Delete the custom hotkey via confirmation dialog
        let deleteButton = window.buttons["Delete"]
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 3))
        deleteButton.click()

        let confirmDelete = window.sheets.firstMatch.buttons["Delete"].exists
            ? window.sheets.firstMatch.buttons["Delete"]
            : app.dialogs.firstMatch.buttons["Delete"]
        XCTAssertTrue(confirmDelete.waitForExistence(timeout: 3))
        confirmDelete.click()
        XCTAssertTrue(window.staticTexts["0 shortcuts"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testSettingsWindowNavigation() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()

        let mainWindow = app.windows["Shortcut Manager"]
        XCTAssertTrue(mainWindow.waitForExistence(timeout: 5))

        mainWindow.typeKey(",", modifierFlags: .command)
        let settingsPredicate = NSPredicate(
            format: "identifier == 'com_apple_SwiftUI_Settings_window' OR title CONTAINS[c] 'Settings'"
        )
        let settingsWindow = app.windows.matching(settingsPredicate).firstMatch
        XCTAssertTrue(settingsWindow.waitForExistence(timeout: 5))

        let cheatSheetTab = settingsWindow.buttons["Cheat Sheet"]
        if cheatSheetTab.waitForExistence(timeout: 2) {
            cheatSheetTab.click()
            XCTAssertTrue(settingsWindow.buttons["Preview Cheat Sheet"].waitForExistence(timeout: 3))
        }

        let backupsTab = settingsWindow.buttons["Backups"]
        if backupsTab.exists {
            backupsTab.click()
            XCTAssertTrue(settingsWindow.staticTexts["Automatic & Manual Snapshots"].waitForExistence(timeout: 3))
        }

        let permissionsTab = settingsWindow.buttons["Permissions"]
        if permissionsTab.exists {
            permissionsTab.click()
        }

        let profilesTab = settingsWindow.buttons["Profiles"]
        if profilesTab.exists {
            profilesTab.click()
        }

        let generalTab = settingsWindow.buttons["General"]
        if generalTab.exists {
            generalTab.click()
            XCTAssertTrue(settingsWindow.staticTexts["Startup & Menu Bar"].waitForExistence(timeout: 3))
            XCTAssertGreaterThanOrEqual(settingsWindow.switches.count, 3)
        }

        settingsWindow.typeKey("w", modifierFlags: .command)
    }
}
