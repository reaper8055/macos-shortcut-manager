import AppKit
import ApplicationServices
import Carbon.HIToolbox
import SwiftUI
import XCTest
@testable import ShortcutManager

/// End-to-end tests for the Guarded Hybrid edit model and actionable `ConflictsListView`.
@MainActor
final class HybridEditAndConflictsTests: XCTestCase, UILayoutTestHarness {
    private var tempDir: TemporaryDirectory!
    private var testDefaultsSuiteName: String!
    private var testDefaults: UserDefaults!
    private var undoManager: UndoManager!

    override func setUp() async throws {
        tempDir = try TemporaryDirectory(prefix: "HybridEditAndConflicts")
        testDefaultsSuiteName = "HybridEditAndConflicts-\(UUID().uuidString)"
        testDefaults = UserDefaults(suiteName: testDefaultsSuiteName)!
        testDefaults.removePersistentDomain(forName: testDefaultsSuiteName)
        undoManager = UndoManager()
        undoManager.groupsByEvent = false
    }

    override func tearDown() async throws {
        undoManager = nil
        if let testDefaultsSuiteName {
            testDefaults?.removePersistentDomain(forName: testDefaultsSuiteName)
        }
        testDefaults = nil
        testDefaultsSuiteName = nil
        tempDir?.cleanup()
        tempDir = nil
    }

    private func makeStore(
        backend: PreferencesBackend = InMemoryPreferencesBackend.seededBaseline(),
        candidateDomains: @escaping @Sendable () -> [String] = { ["com.apple.Safari"] },
        liveHotkeys: Bool = false,
        hotKeyRegistry: (any HotKeyRegistering)? = nil
    ) async -> ShortcutStore {
        let store = ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: backend,
            candidateDomains: candidateDomains,
            liveHotkeys: liveHotkeys,
            hotKeyRegistry: hotKeyRegistry,
            userDefaults: testDefaults
        )
        store.undoManager = undoManager
        await store.reloadAll()
        return store
    }

    // MARK: - AX helpers

    private func findAXElement(
        in window: NSWindow,
        matching predicate: (AXUIElement) -> Bool
    ) -> AXUIElement? {
        guard let axWin = accessibilityWindow(for: window) else { return nil }
        func walk(_ element: AXUIElement) -> AXUIElement? {
            if predicate(element) { return element }
            var childrenRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
               let children = childrenRef as? [AXUIElement] {
                for child in children {
                    if let hit = walk(child) { return hit }
                }
            }
            return nil
        }
        return walk(axWin)
    }

    private func axAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success else { return nil }
        return ref as? String
    }

    private func findAXElement(identifier: String, in window: NSWindow) -> AXUIElement? {
        findAXElement(in: window) { axAttribute($0, kAXIdentifierAttribute as String) == identifier }
    }

    @discardableResult
    private func pressAXElement(_ element: AXUIElement) -> Bool {
        AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    // MARK: - Guarded Hybrid Edit Model

    func testCustomHotkeyHybridInstantEnabledAndComboPreserveDirtyDraftAndSupportRevertAndUndo() async throws {
        let store = await makeStore()
        let ui = UIState()
        let initialCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_D), modifiers: [.control, .option])
        let hk = CustomHotkey(
            name: "Open Docs",
            combo: initialCombo,
            action: HotkeyAction(kind: .openURL, value: "https://example.com"),
            isEnabled: true
        )
        try store.addCustomHotkey(hk)
        undoManager.removeAllActions()

        let (window, _) = hostInWindow(
            CustomHotkeyDetailView(hotkey: hk)
                .environment(store)
                .environment(ui),
            size: NSSize(width: 400, height: 520),
            sizingOptions: []
        )
        defer { window.orderOut(nil) }

        // Clean initial state: no Edited pill and no Revert button
        XCTAssertFalse(ui.hasUnsavedDetailEdits)
        XCTAssertNil(axElementFrame(identifier: "detail.editedPill", in: window))
        XCTAssertNil(axElementFrame(identifier: "detail.revert", in: window))

        // 1. Edit Name -> dirty draft shows "Edited" pill + "Revert" button without auto-saving Name
        let editableFields = allSubviews(in: window.contentView)
            .compactMap { $0 as? NSTextField }
            .filter { $0.isEditable }
        let nameField = try XCTUnwrap(editableFields.first(where: { $0.stringValue == "Open Docs" }))
        nameField.stringValue = "Dirty Unsaved Name"
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: nameField)
        pumpRunLoop(seconds: 0.15)

        XCTAssertTrue(ui.hasUnsavedDetailEdits)
        XCTAssertEqual(store.customHotkey(id: hk.id)?.name, "Open Docs", "Name edits must stay draft until Save Changes")
        XCTAssertNotNil(axElementFrame(identifier: "detail.editedPill", in: window))
        XCTAssertNotNil(axElementFrame(identifier: "detail.revert", in: window))

        // 2. Toggle Enabled -> commits immediately with Undo while keeping dirty Name untouched and no external-update banner
        let enabledToggle = try XCTUnwrap(
            findAXElement(identifier: "detail.enabledToggle", in: window),
            "Expected Enabled toggle control in CustomHotkeyDetailView"
        )
        XCTAssertTrue(pressAXElement(enabledToggle))
        pumpRunLoop(seconds: 0.15)

        XCTAssertEqual(store.customHotkey(id: hk.id)?.isEnabled, false, "Enabled toggle must commit immediately")
        XCTAssertEqual(store.customHotkey(id: hk.id)?.name, "Open Docs", "Instant Enabled must not prematurely save dirty Name")
        XCTAssertEqual(undoManager.undoActionName, "Disable Hotkey")
        XCTAssertTrue(ui.hasUnsavedDetailEdits)
        XCTAssertEqual(nameField.stringValue, "Dirty Unsaved Name")
        let textsAfterToggle = accessibilityTextValues(in: window).map(\.text)
        XCTAssertFalse(
            textsAfterToggle.contains(where: { $0.contains("updated externally") }),
            "Instant Enabled must not falsely raise hasExternalUpdate"
        )

        // 3. Record a new Key Combination -> commits immediately with Undo while preserving dirty Name
        let recordedCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .option])
        let recorderButton = try XCTUnwrap(
            findAXElement(in: window) { el in
                axAttribute(el, kAXRoleAttribute as String) == (kAXButtonRole as String)
                    && (axAttribute(el, kAXDescriptionAttribute as String) == "Shortcut recorder"
                        || axAttribute(el, kAXTitleAttribute as String) == "Shortcut recorder")
            },
            "Expected Shortcut recorder button in CustomHotkeyDetailView"
        )
        XCTAssertTrue(pressAXElement(recorderButton))
        pumpRunLoop(seconds: 0.1)
        XCTAssertTrue(store.isRecording)
        if let keyEvent = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.control, .option],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "k",
            charactersIgnoringModifiers: "k",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_K)
        ) {
            NSApp.sendEvent(keyEvent)
        }
        pumpRunLoop(seconds: 0.15)
        XCTAssertFalse(store.isRecording)
        XCTAssertEqual(store.customHotkey(id: hk.id)?.combo, recordedCombo, "Recording Key Combination must commit immediately")
        XCTAssertEqual(store.customHotkey(id: hk.id)?.name, "Open Docs")
        XCTAssertEqual(undoManager.undoActionName, "Change Shortcut")
        XCTAssertTrue(ui.hasUnsavedDetailEdits)
        XCTAssertEqual(nameField.stringValue, "Dirty Unsaved Name")

        // 4. Clear Key Combination -> commits immediately with Undo while preserving dirty Name
        let clearComboButton = try XCTUnwrap(
            findAXElement(in: window) { el in
                axAttribute(el, kAXRoleAttribute as String) == (kAXButtonRole as String)
                    && (axAttribute(el, kAXDescriptionAttribute as String) == "Clear shortcut"
                        || axAttribute(el, kAXTitleAttribute as String) == "Clear shortcut")
            },
            "Expected Clear shortcut button in CustomHotkeyDetailView"
        )
        XCTAssertTrue(pressAXElement(clearComboButton))
        pumpRunLoop(seconds: 0.15)

        XCTAssertNil(store.customHotkey(id: hk.id)?.combo, "Clearing Key Combination must commit immediately")
        XCTAssertEqual(store.customHotkey(id: hk.id)?.name, "Open Docs")
        XCTAssertEqual(undoManager.undoActionName, "Clear Shortcut")
        XCTAssertTrue(ui.hasUnsavedDetailEdits)
        XCTAssertEqual(nameField.stringValue, "Dirty Unsaved Name")

        // 5. Undo Key Combination clear while Name draft is still dirty -> restores combo without raising external-update banner
        undoManager.undo()
        pumpRunLoop(seconds: 0.15)
        XCTAssertEqual(store.customHotkey(id: hk.id)?.combo, recordedCombo)
        XCTAssertEqual(nameField.stringValue, "Dirty Unsaved Name")
        XCTAssertTrue(ui.hasUnsavedDetailEdits)
        let textsAfterUndo = accessibilityTextValues(in: window).map(\.text)
        XCTAssertFalse(
            textsAfterUndo.contains(where: { $0.contains("updated externally") }),
            "Undoing instant combo change while Name is dirty must sync in lockstep without raising hasExternalUpdate"
        )

        // 6. Click Revert -> reverts dirty Name back to saved value while keeping instant-committed Enabled=false and combo
        let revertButton = try XCTUnwrap(findAXElement(identifier: "detail.revert", in: window))
        XCTAssertTrue(pressAXElement(revertButton))
        pumpRunLoop(seconds: 0.15)

        XCTAssertFalse(ui.hasUnsavedDetailEdits)
        XCTAssertEqual(nameField.stringValue, "Open Docs")
        XCTAssertEqual(store.customHotkey(id: hk.id)?.isEnabled, false)
        XCTAssertEqual(store.customHotkey(id: hk.id)?.combo, recordedCombo)
        XCTAssertNil(axElementFrame(identifier: "detail.editedPill", in: window))
        XCTAssertNil(axElementFrame(identifier: "detail.revert", in: window))
    }

    func testUnreviewedImportedScriptBlocksSilentInstantEnable() async throws {
        let store = await makeStore()
        let ui = UIState()
        let guarded = CustomHotkey(
            name: "Imported Guarded Script",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_G), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .shellScript, value: "echo script"),
            isEnabled: false
        )
        try store.addCustomHotkey(guarded)
        store.recordImportedGuardedHotkeys([guarded.id])
        undoManager.removeAllActions()

        let (window, _) = hostInWindow(
            CustomHotkeyDetailView(hotkey: guarded)
                .environment(store)
                .environment(ui),
            size: NSSize(width: 420, height: 560),
            sizingOptions: []
        )
        defer { window.orderOut(nil) }

        let nativeSwitch = try XCTUnwrap(
            allSubviews(in: window.contentView).compactMap { $0 as? NSSwitch }.first,
            "Expected NSSwitch for Enabled in script CustomHotkeyDetailView"
        )
        XCTAssertEqual(nativeSwitch.state, .off)

        // Trigger the switch as if clicked by the user
        nativeSwitch.state = .on
        nativeSwitch.sendAction(nativeSwitch.action, to: nativeSwitch.target)
        pumpRunLoop(seconds: 0.15)

        // Script Guard must block silent enable: store stays disabled, switch snaps back off, unreviewed set intact
        XCTAssertEqual(store.customHotkey(id: guarded.id)?.isEnabled, false)
        XCTAssertTrue(store.unreviewedImportedHotkeyIDs.contains(guarded.id))
        XCTAssertEqual(nativeSwitch.state, .off)
        XCTAssertFalse(undoManager.canUndo)
    }

    func testDirtyDetailViewsFit340WidthAndAppMenuRevertResetsDraft() async throws {
        let store = await makeStore()

        // 1. Dirty CustomHotkeyDetailView at 340pt narrow inspector width: zero horizontal clipping
        let hk = CustomHotkey(
            name: "Narrow Test",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_N), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .openURL, value: "https://example.com")
        )
        try store.addCustomHotkey(hk)
        let customUI = UIState()
        let (customWindow, _) = hostInWindow(
            CustomHotkeyDetailView(hotkey: hk)
                .environment(store)
                .environment(customUI),
            size: NSSize(width: 340, height: 540),
            sizingOptions: []
        )
        defer { customWindow.orderOut(nil) }

        let customNameField = try XCTUnwrap(
            allSubviews(in: customWindow.contentView)
                .compactMap { $0 as? NSTextField }
                .first(where: { $0.isEditable && $0.stringValue == "Narrow Test" })
        )
        customNameField.stringValue = "Narrow Test Edited"
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: customNameField)
        pumpRunLoop(seconds: 0.15)

        XCTAssertNotNil(axElementFrame(identifier: "detail.editedPill", in: customWindow))
        let customRevertFrame = try XCTUnwrap(axElementFrame(identifier: "detail.revert", inView: customWindow.contentView))
        XCTAssertLessThanOrEqual(customRevertFrame.maxX, 340)
        for frame in buttonBoundsFrames(in: customWindow.contentView) {
            XCTAssertLessThanOrEqual(frame.maxX, 340, "No button may clip past 340pt detail width")
        }

        // 2. Dirty AppMenuShortcutDetailView at 340pt width: Edited pill, Revert unclipped, Revert resets draft
        let lockID = ShortcutEntry.id(forAppMenu: PreferenceDomains.global, title: "Lock Screen")
        let lockEntry = try XCTUnwrap(store.entry(id: lockID))
        let menuUI = UIState()
        let (menuWindow, _) = hostInWindow(
            AppMenuShortcutDetailView(entry: lockEntry)
                .environment(store)
                .environment(menuUI),
            size: NSSize(width: 340, height: 480),
            sizingOptions: []
        )
        defer { menuWindow.orderOut(nil) }

        let menuTitleField = try XCTUnwrap(
            allSubviews(in: menuWindow.contentView)
                .compactMap { $0 as? NSTextField }
                .first(where: { $0.isEditable && $0.stringValue == "Lock Screen" })
        )
        menuTitleField.stringValue = "Lock Screen Edited"
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: menuTitleField)
        pumpRunLoop(seconds: 0.15)

        XCTAssertTrue(menuUI.hasUnsavedDetailEdits)
        XCTAssertNotNil(axElementFrame(identifier: "detail.editedPill", in: menuWindow))
        let menuRevertFrame = try XCTUnwrap(axElementFrame(identifier: "detail.revert", inView: menuWindow.contentView))
        XCTAssertLessThanOrEqual(menuRevertFrame.maxX, 340)
        for frame in buttonBoundsFrames(in: menuWindow.contentView) {
            XCTAssertLessThanOrEqual(frame.maxX, 340, "No App Menu detail button may clip past 340pt width")
        }

        let menuRevertAX = try XCTUnwrap(findAXElement(identifier: "detail.revert", in: menuWindow))
        XCTAssertTrue(pressAXElement(menuRevertAX))
        pumpRunLoop(seconds: 0.15)

        XCTAssertFalse(menuUI.hasUnsavedDetailEdits)
        XCTAssertEqual(menuTitleField.stringValue, "Lock Screen")
        XCTAssertNil(axElementFrame(identifier: "detail.editedPill", in: menuWindow))
        XCTAssertNil(axElementFrame(identifier: "detail.revert", in: menuWindow))
    }

    // MARK: - Actionable ConflictsListView

    func testConflictsListPrecedenceGuidanceMatchesMacOSDispatchRules() {
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command, .option])
        let sys = ShortcutEntry(source: .system(id: 64), title: "Spotlight", category: "Spotlight", combo: combo, isEnabled: true)
        let custom = ShortcutEntry(source: .custom(UUID()), title: "Custom", category: "Custom Hotkeys", combo: combo, isEnabled: true)
        let globalMenu = ShortcutEntry(source: .appMenu(domain: PreferenceDomains.global, menuTitle: "Lock Screen"), title: "Lock Screen", category: "All Applications", combo: combo, isEnabled: true)
        let safariMenu = ShortcutEntry(source: .appMenu(domain: "com.apple.Safari", menuTitle: "Zoom"), title: "Zoom", category: "Safari", combo: combo, isEnabled: true)

        let globalVsMenu = ConflictGroup(combo: combo, scope: nil, entries: [sys, safariMenu])
        XCTAssertEqual(
            ConflictsListView.precedenceNote(for: globalVsMenu),
            "System and Custom Global Hotkeys intercept key presses before App Menu shortcuts receive them."
        )

        let customVsMenu = ConflictGroup(combo: combo, scope: nil, entries: [custom, globalMenu])
        XCTAssertEqual(
            ConflictsListView.precedenceNote(for: customVsMenu),
            "System and Custom Global Hotkeys intercept key presses before App Menu shortcuts receive them."
        )

        let allAppsVsPerApp = ConflictGroup(combo: combo, scope: nil, entries: [globalMenu, safariMenu])
        XCTAssertEqual(
            ConflictsListView.precedenceNote(for: allAppsVsPerApp),
            "The per-app menu shortcut overrides All Applications while that app is frontmost."
        )

        let customVsCustom = ConflictGroup(combo: combo, scope: nil, entries: [custom, ShortcutEntry(source: .custom(UUID()), title: "Other", category: "Custom Hotkeys", combo: combo, isEnabled: true)])
        XCTAssertNil(ConflictsListView.precedenceNote(for: customVsCustom))
    }

    func testConflictsListInlineActionsHotkeyErrorsAndPrecedenceInLiveView() async throws {
        final class DuplicateHotKeyRegistry: HotKeyRegistering {
            private var comboByToken: [UInt32: KeyCombo] = [:]
            private var next: UInt32 = 1
            func register(_ combo: KeyCombo, handler: @escaping () -> Void) throws -> UInt32 {
                if comboByToken.values.contains(combo) {
                    throw HotKeyCenter.RegistrationError.alreadyRegisteredInApp
                }
                let token = next
                next += 1
                comboByToken[token] = combo
                return token
            }
            func unregister(_ token: UInt32) {
                comboByToken.removeValue(forKey: token)
            }
        }

        let store = await makeStore(
            liveHotkeys: true,
            hotKeyRegistry: DuplicateHotKeyRegistry()
        )
        // Match seeded global App Menu "Lock Screen" combo (⌘⎋) with a System shortcut (#79) and two custom hotkeys so:
        // - Global Hotkeys + App Menu precedence note displays
        // - Second custom hotkey fails Carbon registration and surfaces hotkeyErrors inline
        // - Both System and Custom entries expose inline Disable actions
        let lockID = ShortcutEntry.id(forAppMenu: PreferenceDomains.global, title: "Lock Screen")
        let lockCombo = try XCTUnwrap(store.entry(id: lockID)?.combo)
        let sys79ID = ShortcutEntry.id(forSystem: 79)
        try store.setSystemShortcut(id: 79, combo: lockCombo, enabled: true)
        let hk1 = CustomHotkey(
            name: "Conflict Alpha",
            combo: lockCombo,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
        )
        let hk2 = CustomHotkey(
            name: "Conflict Beta",
            combo: lockCombo,
            action: HotkeyAction(kind: .openURL, value: "https://example.com")
        )
        try store.addCustomHotkey(hk1)
        try store.addCustomHotkey(hk2)

        // Also create a second group mixing All Applications + Safari App Menu shortcut
        let menuCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_M), modifiers: [.command, .option])
        try await store.setAppMenuShortcut(domain: PreferenceDomains.global, menuTitle: "Global Action", combo: menuCombo)
        try await store.setAppMenuShortcut(domain: "com.apple.Safari", menuTitle: "Safari Action", combo: menuCombo)
        undoManager.removeAllActions()

        XCTAssertNotNil(store.hotkeyErrors[hk2.id], "Second duplicate custom hotkey must record a registration error")

        let ui = UIState()
        ui.sidebar = .conflicts
        ui.isInspectorPresented = false

        let (window, _) = hostInWindow(
            ConflictsListView()
                .environment(store)
                .environment(ui),
            size: NSSize(width: 560, height: 620),
            sizingOptions: []
        )
        defer { window.orderOut(nil) }

        let hk1EntryID = ShortcutEntry.id(forCustom: hk1.id)
        let hk2EntryID = ShortcutEntry.id(forCustom: hk2.id)
        let safariEntryID = ShortcutEntry.id(forAppMenu: "com.apple.Safari", title: "Safari Action")

        // Verify .contain AX hierarchy exposes inline actions, error label, reveal button, and precedence guidance
        XCTAssertNotNil(findAXElement(identifier: "conflicts.error.\(hk2EntryID)", in: window))
        XCTAssertNotNil(findAXElement(identifier: "conflicts.disable.\(sys79ID)", in: window))
        XCTAssertNotNil(findAXElement(identifier: "conflicts.disable.\(hk1EntryID)", in: window))
        XCTAssertNotNil(findAXElement(identifier: "conflicts.delete.\(lockID)", in: window))
        XCTAssertNotNil(findAXElement(identifier: "conflicts.rebind.\(hk1EntryID)", in: window))
        XCTAssertNotNil(findAXElement(identifier: "conflicts.reveal.\(hk1EntryID)", in: window))
        XCTAssertNotNil(findAXElement(identifier: "conflicts.reveal.\(safariEntryID)", in: window))

        let axTexts = accessibilityTextValues(in: window).map(\.text)
        XCTAssertTrue(
            axTexts.contains(where: { $0.contains("intercept key presses before App Menu shortcuts") }),
            "Expected global-over-menu precedence guidance in ConflictsListView"
        )
        XCTAssertTrue(
            axTexts.contains(where: { $0.contains("overrides All Applications while that app is frontmost") }),
            "Expected per-app-over-global precedence guidance in ConflictsListView"
        )

        // 1. Rebind… selects the entry and opens the inspector
        let rebindButton = try XCTUnwrap(findAXElement(identifier: "conflicts.rebind.\(hk1EntryID)", in: window))
        XCTAssertTrue(pressAXElement(rebindButton))
        pumpRunLoop(seconds: 0.1)
        XCTAssertEqual(ui.selectedEntryID, hk1EntryID)
        XCTAssertTrue(ui.isInspectorPresented)

        // 2. Disable on custom hotkey disables it through store with Undo
        let disableCustomButton = try XCTUnwrap(findAXElement(identifier: "conflicts.disable.\(hk1EntryID)", in: window))
        XCTAssertTrue(pressAXElement(disableCustomButton))
        pumpRunLoop(seconds: 0.15)
        XCTAssertEqual(store.customHotkey(id: hk1.id)?.isEnabled, false)
        XCTAssertTrue(undoManager.canUndo)
        XCTAssertEqual(undoManager.undoActionName, "Disable Hotkey")

        undoManager.undo()
        pumpRunLoop(seconds: 0.15)
        XCTAssertEqual(store.customHotkey(id: hk1.id)?.isEnabled, true)

        // 3. Disable on system shortcut disables it through store with Undo
        let disableSystemButton = try XCTUnwrap(findAXElement(identifier: "conflicts.disable.\(sys79ID)", in: window))
        XCTAssertTrue(pressAXElement(disableSystemButton))
        pumpRunLoop(seconds: 0.15)
        XCTAssertEqual(store.entry(id: sys79ID)?.isEnabled, false)
        XCTAssertEqual(undoManager.undoActionName, "Disable Shortcut")

        undoManager.undo()
        pumpRunLoop(seconds: 0.15)
        XCTAssertEqual(store.entry(id: sys79ID)?.isEnabled, true)

        // 4. Delete… on App Menu entry presents destructive confirmation rather than deleting silently
        let deleteButton = try XCTUnwrap(findAXElement(identifier: "conflicts.delete.\(safariEntryID)", in: window))
        XCTAssertTrue(pressAXElement(deleteButton))
        pumpRunLoop(seconds: 0.15)
        XCTAssertNotNil(
            store.entry(id: safariEntryID),
            "Clicking Delete… in ConflictsListView must ask for confirmation before removing the App Menu shortcut"
        )
    }
}
