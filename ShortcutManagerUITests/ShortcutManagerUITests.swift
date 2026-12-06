import XCTest

private extension XCUIElement {
    @MainActor
    func waitAndTap(timeout: TimeInterval = 3, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(waitForExistence(timeout: timeout), "Expected element to exist before tapping: \(self)", file: file, line: line)
        click()
    }

    @MainActor
    func clearAndType(_ text: String, timeout: TimeInterval = 3, file: StaticString = #filePath, line: UInt = #line) {
        waitAndTap(timeout: timeout, file: file, line: line)
        typeKey("a", modifierFlags: .command)
        typeKey(.delete, modifierFlags: [])
        if !text.isEmpty {
            typeText(text)
        }
    }
}

final class ShortcutManagerUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launchMainWindow() -> (app: XCUIApplication, window: XCUIElement) {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()

        let window = app.windows["Shortcut Manager"]
        XCTAssertTrue(window.waitForExistence(timeout: 5))
        return (app, window)
    }

    @MainActor
    func testSidebarNavigation() throws {
        let (_, window) = launchMainWindow()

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
    }

    @MainActor
    func testWindowMinSizeAndScopeSelectionSync() throws {
        let (_, window) = launchMainWindow()

        XCTAssertGreaterThanOrEqual(window.frame.width, 1020)
        XCTAssertGreaterThanOrEqual(window.frame.height, 560)

        let appMenusAllItem = window.descendants(matching: .any)["sidebar.appMenusAll"]
        let allItem = window.descendants(matching: .any)["sidebar.all"]
        let customItem = window.descendants(matching: .any)["sidebar.custom"]
        let systemAllItem = window.descendants(matching: .any)["sidebar.systemAll"]

        // Select "Lock Screen" in All Apps (row 0, materialized in viewport), verify preservation in All Shortcuts,
        // and verify selection clears when switching to scopes that exclude app menu shortcuts.
        appMenusAllItem.waitAndTap()
        let lockScreenRow = window.staticTexts["Lock Screen"]
        lockScreenRow.waitAndTap()
        XCTAssertTrue(window.staticTexts["App Menu Shortcut"].waitForExistence(timeout: 3))

        allItem.waitAndTap()
        XCTAssertTrue(window.staticTexts["App Menu Shortcut"].waitForExistence(timeout: 3))

        customItem.waitAndTap()
        XCTAssertTrue(window.staticTexts["Select a Shortcut"].waitForExistence(timeout: 3))

        appMenusAllItem.waitAndTap()
        lockScreenRow.waitAndTap()
        XCTAssertTrue(window.staticTexts["App Menu Shortcut"].waitForExistence(timeout: 3))

        allItem.waitAndTap()
        XCTAssertTrue(window.staticTexts["App Menu Shortcut"].waitForExistence(timeout: 3))

        systemAllItem.waitAndTap()
        XCTAssertTrue(window.staticTexts["Select a Shortcut"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testSearchFiltering() throws {
        let (_, window) = launchMainWindow()

        let searchField = window.searchFields.firstMatch
        searchField.clearAndType("Lock Screen")
        XCTAssertTrue(window.staticTexts["1 shortcut"].waitForExistence(timeout: 3))
        XCTAssertTrue(window.staticTexts["Lock Screen"].exists)

        searchField.clearAndType("zzz_no_match_zzz")
        XCTAssertTrue(window.staticTexts["0 shortcuts"].waitForExistence(timeout: 3))
        XCTAssertTrue(window.staticTexts["No Matching Shortcuts"].waitForExistence(timeout: 3))
        let clearFiltersButton = window.buttons["Clear Filters"]
        clearFiltersButton.waitAndTap()
        XCTAssertTrue(window.staticTexts["Lock Screen"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testCustomHotkeyCRUD() throws {
        let (app, window) = launchMainWindow()

        let customItem = window.descendants(matching: .any)["sidebar.custom"]
        XCTAssertTrue(customItem.waitForExistence(timeout: 3))

        // 1. Cancel smoke check on New Custom Hotkey sheet
        let newCustomButton = window.buttons["New Custom Hotkey"]
        newCustomButton.waitAndTap()
        let newSheet = window.sheets.firstMatch
        XCTAssertTrue(newSheet.waitForExistence(timeout: 3))
        newSheet.buttons["Cancel"].waitAndTap()
        XCTAssertTrue(newSheet.waitForNonExistence(timeout: 3))

        // 2. Create a custom hotkey
        newCustomButton.waitAndTap()
        XCTAssertTrue(newSheet.waitForExistence(timeout: 3))
        let sheetNameField = newSheet.textFields["Name"].exists
            ? newSheet.textFields["Name"]
            : newSheet.textFields.firstMatch
        sheetNameField.clearAndType("UI Test Hotkey")
        let createButton = newSheet.buttons["Create Hotkey"]
        XCTAssertTrue(createButton.isEnabled)
        createButton.click()
        XCTAssertTrue(newSheet.waitForNonExistence(timeout: 3))

        customItem.click()
        XCTAssertTrue(window.staticTexts["1 shortcut"].waitForExistence(timeout: 3))
        XCTAssertTrue(window.staticTexts["UI Test Hotkey"].waitForExistence(timeout: 3))

        // 3. Edit the custom hotkey name in the detail inspector
        let detailNameField = window.textFields["Name"].exists
            ? window.textFields["Name"]
            : window.textFields.firstMatch
        detailNameField.clearAndType("Edited UI Hotkey")
        let saveButton = window.buttons["Save Changes"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 3))
        XCTAssertTrue(saveButton.isEnabled)
        saveButton.click()
        XCTAssertTrue(window.staticTexts["Edited UI Hotkey"].waitForExistence(timeout: 3))

        // 4. Delete the custom hotkey via confirmation dialog
        window.buttons["Delete"].waitAndTap()
        let confirmDelete = window.sheets.firstMatch.buttons["Delete"].exists
            ? window.sheets.firstMatch.buttons["Delete"]
            : app.dialogs.firstMatch.buttons["Delete"]
        confirmDelete.waitAndTap()
        XCTAssertTrue(window.staticTexts["0 shortcuts"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testSettingsTabs() throws {
        let (app, mainWindow) = launchMainWindow()

        mainWindow.typeKey(",", modifierFlags: .command)
        let settingsPredicate = NSPredicate(
            format: "identifier == 'com_apple_SwiftUI_Settings_window' OR title CONTAINS[c] 'Settings'"
        )
        let settingsWindow = app.windows.matching(settingsPredicate).firstMatch
        XCTAssertTrue(settingsWindow.waitForExistence(timeout: 5))
        XCTAssertEqual(settingsWindow.frame.width, 580, accuracy: 8, "Settings window width must be narrowed to ~580pt")

        let overflowButtons = settingsWindow.buttons.matching(NSPredicate(format: "label CONTAINS '>>' OR title CONTAINS '>>'"))
        XCTAssertEqual(overflowButtons.count, 0)
        let clippedIndicators = settingsWindow.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier CONTAINS 'Clipped'"))
            .allElementsBoundByIndex
            .filter { $0.isHittable }
        XCTAssertTrue(clippedIndicators.isEmpty)

        for tabTitle in ["General", "Cheat Sheet", "Backups", "Permissions", "Profiles"] {
            let tabButton = settingsWindow.buttons[tabTitle]
            XCTAssertTrue(tabButton.waitForExistence(timeout: 3), "Expected Settings tab '\(tabTitle)'")
            XCTAssertTrue(tabButton.isHittable, "Settings tab '\(tabTitle)' should not be hidden in >> overflow")
        }

        settingsWindow.buttons["Cheat Sheet"].waitAndTap()
        XCTAssertTrue(settingsWindow.buttons["Preview Cheat Sheet"].waitForExistence(timeout: 3))

        settingsWindow.buttons["Backups"].waitAndTap()
        XCTAssertTrue(settingsWindow.staticTexts["Automatic & Manual Snapshots"].waitForExistence(timeout: 3))

        settingsWindow.buttons["Permissions"].waitAndTap()
        XCTAssertTrue(settingsWindow.staticTexts["Accessibility"].waitForExistence(timeout: 3))

        settingsWindow.buttons["Profiles"].waitAndTap()
        XCTAssertTrue(settingsWindow.buttons["Export Profile…"].waitForExistence(timeout: 3))
        XCTAssertTrue(settingsWindow.buttons["Import Profile…"].waitForExistence(timeout: 3))

        settingsWindow.buttons["General"].waitAndTap()
        XCTAssertTrue(settingsWindow.staticTexts["Startup & Menu Bar"].waitForExistence(timeout: 3))
        XCTAssertTrue(settingsWindow.staticTexts["Global Hotkeys"].waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(settingsWindow.switches.count, 4)

        let pauseSwitch = settingsWindow.switches["Pause custom global hotkeys"]
        pauseSwitch.waitAndTap()

        settingsWindow.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(settingsWindow.waitForNonExistence(timeout: 3))

        let pausedStatusText = mainWindow.staticTexts["Custom global hotkeys are paused"]
        XCTAssertTrue(pausedStatusText.waitForExistence(timeout: 3))
        let resumeButton = mainWindow.buttons["statusbar.pausedResume"].exists
            ? mainWindow.buttons["statusbar.pausedResume"]
            : mainWindow.buttons["Resume custom global hotkeys"]
        resumeButton.waitAndTap()
        XCTAssertTrue(pausedStatusText.waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testRecorderStopsOnSettingsWindowAndTabPassThrough() throws {
        let (app, window) = launchMainWindow()

        // 1. Tab passes through and stops active recording in sheet.
        window.buttons["New Custom Hotkey"].waitAndTap()
        let newSheet = window.sheets.firstMatch
        XCTAssertTrue(newSheet.waitForExistence(timeout: 3))

        let sheetRecorder = newSheet.buttons["Shortcut recorder"]
        sheetRecorder.waitAndTap()
        XCTAssertEqual(sheetRecorder.value as? String, "Recording")

        newSheet.typeKey(.tab, modifierFlags: [])
        XCTAssertEqual(sheetRecorder.value as? String, "None")

        newSheet.buttons["Cancel"].waitAndTap()
        XCTAssertTrue(newSheet.waitForNonExistence(timeout: 3))

        // 2. Opening Settings via the app menu while main-window recorder is active stops recording.
        let filterRecorder = window.buttons["Filter by key"]
        filterRecorder.waitAndTap()
        XCTAssertEqual(filterRecorder.value as? String, "Recording")

        let appMenu = app.menuBars.menuBarItems.element(boundBy: 1)
        appMenu.waitAndTap()
        let settingsMenuItem = app.menuBars.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Settings'")).firstMatch
        settingsMenuItem.waitAndTap()

        let settingsPredicate = NSPredicate(
            format: "identifier == 'com_apple_SwiftUI_Settings_window' OR title CONTAINS[c] 'Settings'"
        )
        let settingsWindow = app.windows.matching(settingsPredicate).firstMatch
        XCTAssertTrue(settingsWindow.waitForExistence(timeout: 5))
        XCTAssertEqual(settingsWindow.frame.width, 580, accuracy: 8, "Settings window width must be narrowed to ~580pt")
        settingsWindow.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(settingsWindow.waitForNonExistence(timeout: 3))

        XCTAssertEqual(filterRecorder.value as? String, "None")
    }

    @MainActor
    func testNewCustomHotkeyURLValidation() throws {
        let (_, window) = launchMainWindow()

        window.buttons["New Custom Hotkey"].waitAndTap()
        let newSheet = window.sheets.firstMatch
        XCTAssertTrue(newSheet.waitForExistence(timeout: 3))

        let nameField = newSheet.textFields["Name"].exists
            ? newSheet.textFields["Name"]
            : newSheet.textFields.firstMatch
        nameField.clearAndType("URL Validation Test")

        let actionPicker = newSheet.popUpButtons["Action Type"].exists
            ? newSheet.popUpButtons["Action Type"]
            : newSheet.popUpButtons.element(boundBy: 0)
        actionPicker.waitAndTap()
        actionPicker.menuItems["Open URL / File"].waitAndTap()

        let urlField = newSheet.textFields["URL or Path"].exists
            ? newSheet.textFields["URL or Path"]
            : newSheet.textFields.element(boundBy: 1)
        urlField.clearAndType("/Applications/Safari.app")

        XCTAssertTrue(
            newSheet.staticTexts["Blocked executable, script, or application target"].waitForExistence(timeout: 3)
        )
        let createButton = newSheet.buttons["Create Hotkey"]
        XCTAssertFalse(createButton.isEnabled)

        urlField.clearAndType("https://example.com")
        XCTAssertTrue(createButton.isEnabled)

        newSheet.buttons["Cancel"].waitAndTap()
        XCTAssertTrue(newSheet.waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testEscapeCancelsRecordingWithoutDismissingSheetAndDismissesWhenIdle() throws {
        let (_, window) = launchMainWindow()

        // 1. New Custom Hotkey sheet
        window.buttons["New Custom Hotkey"].waitAndTap()
        let customSheet = window.sheets.firstMatch
        XCTAssertTrue(customSheet.waitForExistence(timeout: 3))

        let customRecorder = customSheet.buttons["Shortcut recorder"]
        customRecorder.waitAndTap()
        XCTAssertEqual(customRecorder.value as? String, "Recording")

        // Escape while recording stops only recording; sheet stays open
        customSheet.typeKey(.escape, modifierFlags: [])
        XCTAssertEqual(customRecorder.value as? String, "None")
        XCTAssertTrue(customSheet.exists)

        // Escape while idle dismisses the sheet
        customSheet.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(customSheet.waitForNonExistence(timeout: 3))

        // 2. New App Menu Shortcut sheet
        window.buttons["New App Shortcut"].waitAndTap()
        let menuSheet = window.sheets.firstMatch
        XCTAssertTrue(menuSheet.waitForExistence(timeout: 3))

        let menuRecorder = menuSheet.buttons["Shortcut recorder"]
        menuRecorder.waitAndTap()
        XCTAssertEqual(menuRecorder.value as? String, "Recording")

        menuSheet.typeKey(.escape, modifierFlags: [])
        XCTAssertEqual(menuRecorder.value as? String, "None")
        XCTAssertTrue(menuSheet.exists)

        menuSheet.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(menuSheet.waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testScriptEditorReturnInsertsNewlineInsteadOfSubmittingSheet() throws {
        let (_, window) = launchMainWindow()

        window.buttons["New Custom Hotkey"].waitAndTap()
        let newSheet = window.sheets.firstMatch
        XCTAssertTrue(newSheet.waitForExistence(timeout: 3))

        let nameField = newSheet.textFields["Name"].exists
            ? newSheet.textFields["Name"]
            : newSheet.textFields.firstMatch
        nameField.clearAndType("Multi-line Script Test")

        let actionPicker = newSheet.popUpButtons["Action Type"].exists
            ? newSheet.popUpButtons["Action Type"]
            : newSheet.popUpButtons.element(boundBy: 0)
        actionPicker.waitAndTap()
        actionPicker.menuItems["Run Shell Script"].waitAndTap()

        let scriptEditor = newSheet.textViews["Shell script"].exists
            ? newSheet.textViews["Shell script"]
            : newSheet.textViews.firstMatch
        scriptEditor.waitAndTap()
        scriptEditor.typeText("echo first")
        scriptEditor.typeKey(.return, modifierFlags: [])
        scriptEditor.typeText("echo second")

        XCTAssertTrue(newSheet.exists, "Pressing Return in MonospacedScriptEditor must not submit the sheet")
        let editorValue = scriptEditor.value as? String ?? ""
        XCTAssertTrue(editorValue.contains("echo first\necho second"), "Expected newline in script editor, got: \(editorValue)")

        let createButton = newSheet.buttons["Create Hotkey"]
        XCTAssertTrue(createButton.isEnabled)
        createButton.click()
        XCTAssertTrue(newSheet.waitForNonExistence(timeout: 3))
        XCTAssertTrue(window.staticTexts["Multi-line Script Test"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testBackupsTabInspectCompareAndDeleteFlow() throws {
        let (app, mainWindow) = launchMainWindow()

        mainWindow.typeKey(",", modifierFlags: .command)
        let settingsPredicate = NSPredicate(
            format: "identifier == 'com_apple_SwiftUI_Settings_window' OR title CONTAINS[c] 'Settings'"
        )
        let settingsWindow = app.windows.matching(settingsPredicate).firstMatch
        XCTAssertTrue(settingsWindow.waitForExistence(timeout: 5))
        XCTAssertEqual(settingsWindow.frame.width, 580, accuracy: 8, "Settings window width must be narrowed to ~580pt")

        settingsWindow.buttons["Backups"].waitAndTap()
        XCTAssertTrue(settingsWindow.staticTexts["Automatic & Manual Snapshots"].waitForExistence(timeout: 3))

        // 1. Create a manual snapshot
        settingsWindow.buttons["Create Snapshot Now"].waitAndTap()
        let manualRow = settingsWindow.staticTexts.matching(
            NSPredicate(format: "value CONTAINS 'Manual snapshot' AND value CONTAINS 'Manual'")
        ).firstMatch
        XCTAssertTrue(manualRow.waitForExistence(timeout: 3))

        // 2. Inspect the snapshot sheet and dismiss via Done
        let inspectButton = settingsWindow.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Inspect '")
        ).firstMatch
        inspectButton.waitAndTap()
        let inspectSheet = settingsWindow.sheets.firstMatch
        XCTAssertTrue(inspectSheet.waitForExistence(timeout: 3))
        XCTAssertTrue(inspectSheet.staticTexts["Manual snapshot"].waitForExistence(timeout: 3))
        inspectSheet.buttons["Done"].waitAndTap()
        XCTAssertTrue(inspectSheet.waitForNonExistence(timeout: 3))

        // 3. Open Compare Snapshots sheet and dismiss via Done
        settingsWindow.buttons["Compare Snapshots…"].waitAndTap()
        let diffSheet = settingsWindow.sheets.firstMatch
        XCTAssertTrue(diffSheet.waitForExistence(timeout: 3))
        XCTAssertTrue(diffSheet.staticTexts["Compare Snapshots"].waitForExistence(timeout: 3))
        diffSheet.buttons["Done"].waitAndTap()
        XCTAssertTrue(diffSheet.waitForNonExistence(timeout: 3))

        // 4. Open More actions menu -> Delete Snapshot… -> confirm Delete Last Remaining Snapshot?
        let moreButton = settingsWindow.menuButtons.firstMatch
        moreButton.waitAndTap()
        settingsWindow.menuItems["Delete Snapshot…"].waitAndTap()

        let deleteConfirm = settingsWindow.sheets.firstMatch.buttons["Delete Snapshot"].exists
            ? settingsWindow.sheets.firstMatch.buttons["Delete Snapshot"]
            : app.dialogs.firstMatch.buttons["Delete Snapshot"]
        deleteConfirm.waitAndTap()

        XCTAssertTrue(settingsWindow.staticTexts["No Backups Yet"].waitForExistence(timeout: 3))
        settingsWindow.typeKey("w", modifierFlags: .command)
    }

    @MainActor
    func testRecorderStabilityAndDirtyDraftPreservedAcrossSearch() throws {
        let (_, window) = launchMainWindow()

        // 1. Filter by key recorder does not jump horizontally when clicked
        let filterRecorder = window.buttons["Filter by key"]
        XCTAssertTrue(filterRecorder.waitForExistence(timeout: 3))
        let filterFrameBefore = filterRecorder.frame
        filterRecorder.click()
        XCTAssertEqual(filterRecorder.value as? String, "Recording")
        let filterFrameDuring = filterRecorder.frame
        XCTAssertEqual(filterFrameDuring.minX, filterFrameBefore.minX, accuracy: 1.0)
        XCTAssertEqual(filterFrameDuring.minY, filterFrameBefore.minY, accuracy: 1.0)
        window.typeKey(.escape, modifierFlags: [])
        XCTAssertEqual(filterRecorder.value as? String, "None")

        // 2. New Custom Hotkey sheet recorder does not jump horizontally when recording starts
        window.buttons["New Custom Hotkey"].waitAndTap()
        let newSheet = window.sheets.firstMatch
        XCTAssertTrue(newSheet.waitForExistence(timeout: 3))
        let sheetRecorder = newSheet.buttons["Shortcut recorder"]
        XCTAssertTrue(sheetRecorder.waitForExistence(timeout: 3))
        let sheetFrameBefore = sheetRecorder.frame
        sheetRecorder.click()
        XCTAssertEqual(sheetRecorder.value as? String, "Recording")
        let sheetFrameDuring = sheetRecorder.frame
        XCTAssertEqual(sheetFrameDuring.minX, sheetFrameBefore.minX, accuracy: 1.0)
        XCTAssertEqual(sheetFrameDuring.minY, sheetFrameBefore.minY, accuracy: 1.0)
        newSheet.typeKey(.escape, modifierFlags: [])
        XCTAssertEqual(sheetRecorder.value as? String, "None")

        // 3. Create custom hotkey, make dirty edit, filter it out via search, then clear search -> draft preserved
        let nameField = newSheet.textFields["Name"].exists
            ? newSheet.textFields["Name"]
            : newSheet.textFields.firstMatch
        nameField.clearAndType("Draft Survival Hotkey")
        newSheet.buttons["Create Hotkey"].waitAndTap()
        XCTAssertTrue(newSheet.waitForNonExistence(timeout: 3))

        let detailNameField = window.textFields["Name"].exists
            ? window.textFields["Name"]
            : window.textFields.firstMatch
        detailNameField.clearAndType("Edited Unsaved Draft")
        let saveButton = window.buttons["Save Changes"]
        XCTAssertTrue(saveButton.waitForExistence(timeout: 3))
        XCTAssertTrue(saveButton.isEnabled)

        let searchField = window.searchFields.firstMatch
        searchField.clearAndType("zzz_no_match_zzz")
        XCTAssertTrue(window.staticTexts["0 shortcuts"].waitForExistence(timeout: 3))
        XCTAssertTrue(saveButton.exists)
        XCTAssertTrue(saveButton.isEnabled)
        XCTAssertEqual(detailNameField.value as? String, "Edited Unsaved Draft")

        window.buttons["Clear Filters"].waitAndTap()
        XCTAssertTrue(window.staticTexts["Draft Survival Hotkey"].waitForExistence(timeout: 3))
        XCTAssertTrue(saveButton.isEnabled)
    }

    @MainActor
    func testFormsURLWidthAndScriptSheetExpandEditor() throws {
        let (_, window) = launchMainWindow()

        window.buttons["New Custom Hotkey"].waitAndTap()
        let newSheet = window.sheets.firstMatch
        XCTAssertTrue(newSheet.waitForExistence(timeout: 3))

        // 1. Calm blank form: no empty-combo orange warning on initial open, compact height <= 540
        XCTAssertLessThanOrEqual(newSheet.frame.height, 540)
        XCTAssertFalse(newSheet.staticTexts["Key Combination is empty — this enabled hotkey won't trigger globally."].exists)

        let nameField = newSheet.textFields["Name"].exists
            ? newSheet.textFields["Name"]
            : newSheet.textFields.firstMatch
        nameField.clearAndType("Form Validation Flow")

        // 2. Open URL / File: full-width URL or Path text field (>= 200pt)
        let actionPicker = newSheet.popUpButtons["Action Type"].exists
            ? newSheet.popUpButtons["Action Type"]
            : newSheet.popUpButtons.element(boundBy: 0)
        actionPicker.waitAndTap()
        actionPicker.menuItems["Open URL / File"].waitAndTap()

        let urlField = newSheet.textFields["URL or Path"]
        XCTAssertTrue(urlField.waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(urlField.frame.width, 200, "URL or Path text field must be full-width")
        urlField.clearAndType("https://example.com")

        // 3. Switch to Run Shell Script -> sheet auto-expands (>= 560pt height) & Expand/Collapse Editor works
        actionPicker.waitAndTap()
        actionPicker.menuItems["Run Shell Script"].waitAndTap()

        let expandButton = newSheet.buttons["Expand Editor"]
        XCTAssertTrue(expandButton.waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(newSheet.frame.height, 560)

        let scriptEditor = newSheet.textViews["Shell script"]
        XCTAssertTrue(scriptEditor.waitForExistence(timeout: 3))
        let inlineScriptHeight = scriptEditor.frame.height
        scriptEditor.waitAndTap()
        scriptEditor.typeText("echo hello")

        expandButton.click()
        let collapseButton = newSheet.buttons["Collapse Editor"]
        XCTAssertTrue(collapseButton.waitForExistence(timeout: 3))
        XCTAssertTrue(scriptEditor.waitForExistence(timeout: 3))
        XCTAssertGreaterThan(scriptEditor.frame.height, inlineScriptHeight)

        collapseButton.click()
        XCTAssertTrue(expandButton.waitForExistence(timeout: 3))

        newSheet.buttons["Create Hotkey"].waitAndTap()
        XCTAssertTrue(newSheet.waitForNonExistence(timeout: 3))

        // 4. Detail pane Expand / Collapse Editor preserves Save Changes and Test Action
        let detailExpandButton = window.buttons["Expand Editor"]
        XCTAssertTrue(detailExpandButton.waitForExistence(timeout: 3))
        detailExpandButton.click()

        let detailCollapseButton = window.buttons["Collapse Editor"]
        XCTAssertTrue(detailCollapseButton.waitForExistence(timeout: 3))
        XCTAssertTrue(window.buttons["Save Changes"].exists)
        XCTAssertTrue(window.buttons["Test Action"].exists)

        detailCollapseButton.click()
        XCTAssertTrue(detailExpandButton.waitForExistence(timeout: 3))
    }

    @MainActor
    func testChainedFilterBarAndInlineSearch() throws {
        let (_, window) = launchMainWindow()

        func popoverButton(_ identifier: String) -> XCUIElement {
            let pop = window.popovers.firstMatch
            if pop.exists {
                let candidate = pop.buttons[identifier]
                if candidate.exists { return candidate }
            }
            return window.buttons[identifier]
        }

        // 1. Inline search field inside Omnibox is visible (>= 180pt) and responds to ⌘F + Clear
        let searchField = window.searchFields.firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(searchField.frame.width, 180)

        window.typeKey("f", modifierFlags: .command)
        searchField.typeText("Lock Screen")
        XCTAssertTrue(window.staticTexts["1 shortcut"].waitForExistence(timeout: 3))
        XCTAssertTrue(window.staticTexts["Lock Screen"].exists)

        let clearButton = window.buttons["filter.clear"].exists
            ? window.buttons["filter.clear"]
            : window.buttons["Clear"]
        clearButton.waitAndTap()
        XCTAssertTrue(window.staticTexts["Lock Screen"].waitForExistence(timeout: 3))
        XCTAssertTrue(clearButton.waitForNonExistence(timeout: 3))

        // 2. Open + Filter popover -> toggle Modified -> verify Clear stays hidden while popover is open -> Done -> Clear appears -> toggle off cleanly
        let filterMenuButton = window.buttons["filter.menu"]
        filterMenuButton.waitAndTap()
        let modifiedOption = popoverButton("filter.modified")
        modifiedOption.waitAndTap()
        XCTAssertFalse(
            window.buttons["filter.clear"].exists,
            "Omnibox Clear pill must remain hidden while Filter Shortcuts popover is open"
        )
        popoverButton("Done").waitAndTap()

        XCTAssertTrue(window.staticTexts["1 shortcut"].waitForExistence(timeout: 3))
        XCTAssertTrue(window.staticTexts["Lock Screen"].exists)
        XCTAssertEqual(filterMenuButton.label, "Filters, 1 active")
        XCTAssertTrue(clearButton.waitForExistence(timeout: 3))

        filterMenuButton.waitAndTap()
        XCTAssertFalse(
            window.buttons["filter.clear"].exists,
            "Omnibox Clear pill must hide again whenever Filter Shortcuts popover reopens"
        )
        popoverButton("filter.modified").waitAndTap()
        popoverButton("Done").waitAndTap()
        XCTAssertTrue(clearButton.waitForNonExistence(timeout: 3))
        XCTAssertEqual(filterMenuButton.label, "Add filter")

        // 3. Cycle Source: App Menus (1 item, "Any Application" reset row) -> System inside one popover session,
        // verify "Mission Control" remains unclipped & hittable without scrolling, narrow with State + search, then Clear
        filterMenuButton.waitAndTap()
        popoverButton("filter.source.appMenu").waitAndTap()
        let appResetRow = popoverButton("filter.category.all")
        XCTAssertTrue(appResetRow.waitForExistence(timeout: 3))
        XCTAssertEqual(appResetRow.label, "Any Application")

        popoverButton("filter.source.system").waitAndTap()
        let missionControlOption = popoverButton("filter.category.Mission Control")
        XCTAssertTrue(missionControlOption.waitForExistence(timeout: 3))
        XCTAssertTrue(
            missionControlOption.isHittable,
            "Mission Control category row must remain unclipped and hittable after cycling App Menus -> System"
        )
        missionControlOption.click()
        popoverButton("filter.state.disabled").waitAndTap()
        XCTAssertFalse(window.buttons["filter.clear"].exists)
        popoverButton("Done").waitAndTap()

        XCTAssertTrue(window.staticTexts["Switch to Desktop 1"].waitForExistence(timeout: 3))
        XCTAssertFalse(window.staticTexts["Lock Screen"].exists)
        XCTAssertEqual(filterMenuButton.label, "Filters, 3 active")

        searchField.clearAndType("Desktop 1")
        XCTAssertTrue(window.staticTexts["1 shortcut"].waitForExistence(timeout: 3))
        clearButton.waitAndTap()
        XCTAssertTrue(window.staticTexts["Lock Screen"].waitForExistence(timeout: 3))
        XCTAssertTrue(clearButton.waitForNonExistence(timeout: 3))

        // 4. Combine State (Disabled Only) + Source (App Menus) -> 0 shortcuts -> Clear Filters
        filterMenuButton.waitAndTap()
        popoverButton("filter.state.disabled").waitAndTap()
        popoverButton("filter.source.appMenu").waitAndTap()
        popoverButton("Done").waitAndTap()

        XCTAssertTrue(window.staticTexts["0 shortcuts"].waitForExistence(timeout: 3))
        XCTAssertTrue(window.staticTexts["No Matching Shortcuts"].waitForExistence(timeout: 3))

        window.buttons["Clear Filters"].waitAndTap()
        XCTAssertTrue(window.staticTexts["Lock Screen"].waitForExistence(timeout: 3))
    }
}
