import AppKit
import ApplicationServices
import Carbon.HIToolbox
import OSLog
import SwiftUI
import XCTest
@testable import ShortcutManager

@MainActor
final class UIEndToEndFlowTests: XCTestCase, UILayoutTestHarness {
    private var tempDir: TemporaryDirectory!
    private var testDefaultsSuiteName: String!
    private var testDefaults: UserDefaults!

    override func setUp() async throws {
        tempDir = try TemporaryDirectory(prefix: "UIEndToEndFlowTests")
        testDefaultsSuiteName = "UIEndToEndFlowTests-\(UUID().uuidString)"
        testDefaults = UserDefaults(suiteName: testDefaultsSuiteName)!
        testDefaults.removePersistentDomain(forName: testDefaultsSuiteName)
    }

    override func tearDown() async throws {
        if let testDefaultsSuiteName {
            testDefaults?.removePersistentDomain(forName: testDefaultsSuiteName)
        }
        testDefaults = nil
        testDefaultsSuiteName = nil
        tempDir?.cleanup()
        tempDir = nil
    }

    // MARK: - Helpers

    private func makeStore(
        backend: PreferencesBackend = InMemoryPreferencesBackend.seededBaseline(),
        candidateDomains: @escaping @Sendable () -> [String] = { ["com.apple.Safari", "com.apple.TextEdit"] }
    ) -> ShortcutStore {
        ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: backend,
            candidateDomains: candidateDomains,
            userDefaults: testDefaults
        )
    }

    /// Flow tests host borderless, non-self-sizing windows by default.
    private func hostFlowWindow<V: View>(
        _ rootView: V,
        size: NSSize = NSSize(width: 1220, height: 740),
        styleMask: NSWindow.StyleMask = [.borderless],
        sizingOptions: NSHostingSizingOptions = []
    ) -> (window: NSWindow, controller: NSHostingController<V>) {
        hostInWindow(
            rootView,
            size: size,
            styleMask: styleMask,
            sizingOptions: sizingOptions,
            origin: NSPoint(x: 80, y: 80),
            settleSeconds: 0.22
        )
    }

    private func conflictsListTableView(in root: NSView?) -> NSTableView? {
        allSubviews(in: root)
            .compactMap { $0 as? NSTableView }
            .first { $0.tableColumns.count < 4 && String(describing: type(of: $0)).contains("List") || String(describing: type(of: $0)) == "SwiftUIOutlineListView" }
    }

    private func textFieldValues(in root: NSView?) -> [String] {
        allSubviews(in: root)
            .compactMap { ($0 as? NSTextField)?.stringValue }
            .filter { !$0.isEmpty }
    }

    private func windowHasAccessibilityLabel(_ target: String, in window: NSWindow) -> Bool {
        let markerTitle = window.title.isEmpty ? "FlowAXWindow-\(UUID().uuidString)" : window.title
        if window.title.isEmpty {
            window.title = markerTitle
        }
        let appAX = AXUIElementCreateApplication(getpid())
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appAX, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let axWindows = windowsRef as? [AXUIElement] else {
            return false
        }
        guard let targetWindow = axWindows.first(where: { win in
            var titleRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(win, kAXTitleAttribute as CFString, &titleRef) == .success else {
                return false
            }
            return (titleRef as? String) == markerTitle
        }) else {
            return false
        }
        func walk(_ element: AXUIElement) -> Bool {
            for attr in [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute] {
                var valRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, attr as CFString, &valRef) == .success,
                   let value = valRef as? String,
                   value.contains(target) {
                    return true
                }
            }
            var childrenRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
               let children = childrenRef as? [AXUIElement] {
                for child in children where walk(child) {
                    return true
                }
            }
            return false
        }
        return walk(targetWindow)
    }

    private func textViewValues(in root: NSView?) -> [String] {
        allSubviews(in: root)
            .compactMap { ($0 as? NSTextView)?.string }
            .filter { !$0.isEmpty }
    }

    private func popUpButtons(in root: NSView?) -> [NSPopUpButton] {
        allSubviews(in: root)
            .compactMap { $0 as? NSPopUpButton }
            .filter { !$0.pullsDown }
    }

    private func tableScrollHeight(in root: NSView?) -> CGFloat {
        entriesTableView(in: root)?.enclosingScrollView?.frame.height ?? 0
    }

    private func assertAllPickersValid(
        in root: NSView?,
        since testStart: Date,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for popUp in popUpButtons(in: root) {
            XCTAssertGreaterThanOrEqual(
                popUp.indexOfSelectedItem,
                0,
                "NSPopUpButton must have a valid selected item (itemTitles=\(popUp.itemTitles))",
                file: file,
                line: line
            )
            XCTAssertNotNil(
                popUp.selectedItem,
                "NSPopUpButton selectedItem must be non-nil (itemTitles=\(popUp.itemTitles))",
                file: file,
                line: line
            )
        }

        if let logStore = try? OSLogStore(scope: .currentProcessIdentifier) {
            let position = logStore.position(date: testStart)
            if let entries = try? logStore.getEntries(at: position) {
                let pickerWarnings = entries
                    .compactMap { $0 as? OSLogEntryLog }
                    .map(\.composedMessage)
                    .filter { $0.contains("Invalid Configuration") || $0.contains("does not have an associated tag") }
                XCTAssertTrue(
                    pickerWarnings.isEmpty,
                    "Unexpected SwiftUI Picker warnings: \(pickerWarnings)",
                    file: file,
                    line: line
                )
            }
        }
    }

    // MARK: - 12 E2E Screen-Region Flows

    func testFlow01_LaunchInitialStateAndNoStaleSelection() async throws {
        let start = Date()
        let store = makeStore()
        await store.reloadAll()
        let ui = UIState()

        let (window, _) = hostFlowWindow(
            MainView()
                .environment(store)
                .environment(ui)
        )
        defer { window.orderOut(nil) }

        XCTAssertEqual(ui.sidebar, .all)
        XCTAssertNil(ui.selectedEntryID)
        XCTAssertFalse(ui.hasUnsavedDetailEdits)

        let table = try XCTUnwrap(entriesTableView(in: window.contentView))
        XCTAssertEqual(table.numberOfRows, store.allEntries.count)
        XCTAssertEqual(table.selectedRow, -1)
        XCTAssertEqual(MainView.filterCountLabel(count: 1, isConflicts: false), "1 shortcut")
        XCTAssertEqual(MainView.filterCountLabel(count: store.allEntries.count, isConflicts: false), "\(store.allEntries.count) shortcuts")
        assertAllPickersValid(in: window.contentView, since: start)
    }

    func testFlow02_SidebarSwitchClearsStaleDetailAndShowsEmptyStates() async throws {
        let start = Date()
        let store = makeStore()
        await store.reloadAll()
        let ui = UIState()
        ui.selectedEntryID = ShortcutEntry.id(forSystem: 79)

        let (window, _) = hostFlowWindow(
            MainView()
                .environment(store)
                .environment(ui)
        )
        defer { window.orderOut(nil) }

        XCTAssertNotNil(entriesTableView(in: window.contentView))

        // Switching to empty Custom Hotkeys clears stale detail selection and replaces Table with empty state.
        ui.sidebar = .custom
        pumpRunLoop()
        XCTAssertNil(ui.selectedEntryID)
        XCTAssertFalse(ui.hasUnsavedDetailEdits)
        XCTAssertNil(entriesTableView(in: window.contentView), "Empty .custom scope should render ContentUnavailableView instead of Table")

        // Switching to Conflicts when empty keeps nil selection and renders empty conflicts view.
        ui.sidebar = .conflicts
        pumpRunLoop()
        XCTAssertNil(ui.selectedEntryID)
        XCTAssertNil(entriesTableView(in: window.contentView))

        // Removing all app menus and switching to App Menus renders empty state instead of Table.
        try await store.removeAppMenuShortcut(domain: PreferenceDomains.global, menuTitle: "Lock Screen")
        ui.sidebar = .appMenusAll
        pumpRunLoop()
        XCTAssertNil(ui.selectedEntryID)
        XCTAssertNil(entriesTableView(in: window.contentView))
        assertAllPickersValid(in: window.contentView, since: start)
    }

    func testFlow03_SearchAndComboFilterClearsStaleDetailAndShowsSingularPluralCounts() async throws {
        let start = Date()
        let store = makeStore()
        await store.reloadAll()
        let ui = UIState()

        let lockScreenID = ShortcutEntry.id(forAppMenu: PreferenceDomains.global, title: "Lock Screen")
        ui.selectedEntryID = lockScreenID

        let (window, _) = hostFlowWindow(
            MainView()
                .environment(store)
                .environment(ui)
        )
        defer { window.orderOut(nil) }

        // Search matching 1 item keeps selection and displays singular "1 shortcut".
        ui.searchText = "Lock Screen"
        pumpRunLoop()
        XCTAssertEqual(ui.selectedEntryID, lockScreenID)
        let filteredTable = try XCTUnwrap(entriesTableView(in: window.contentView))
        XCTAssertEqual(filteredTable.numberOfRows, 1)
        XCTAssertEqual(MainView.filterCountLabel(count: filteredTable.numberOfRows, isConflicts: false), "1 shortcut")

        // Search matching 0 items clears stale detail and replaces Table with "No Matching Shortcuts" empty state.
        ui.searchText = "zzz_definitely_missing"
        pumpRunLoop()
        XCTAssertNil(ui.selectedEntryID)
        XCTAssertFalse(ui.hasUnsavedDetailEdits)
        XCTAssertNil(entriesTableView(in: window.contentView))

        // Combo filter reconciliation.
        ui.searchText = ""
        ui.selectedEntryID = lockScreenID
        pumpRunLoop()
        XCTAssertEqual(ui.selectedEntryID, lockScreenID)

        let unmatchedCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.control, .option, .command])
        ui.comboFilter = unmatchedCombo
        pumpRunLoop()
        XCTAssertNil(ui.selectedEntryID)
        XCTAssertNil(entriesTableView(in: window.contentView))

        // Conflict count singular ("1 conflict") vs plural ("2 conflicts").
        ui.comboFilter = nil
        let conflictCombo1 = KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .command])
        let conflictCombo2 = KeyCombo(keyCode: UInt16(kVK_ANSI_J), modifiers: [.control, .command])
        try store.addCustomHotkey(CustomHotkey(name: "C1", combo: conflictCombo1, action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")))
        try store.addCustomHotkey(CustomHotkey(name: "C2", combo: conflictCombo1, action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")))
        ui.sidebar = .conflicts
        pumpRunLoop()
        let oneGroupCount = store.filteredConflictGroups(
            criteria: ShortcutFilterCriteria(query: ui.searchText, comboFilter: ui.comboFilter)
        ).count
        XCTAssertEqual(MainView.filterCountLabel(count: oneGroupCount, isConflicts: true), "1 conflict")

        try store.addCustomHotkey(CustomHotkey(name: "C3", combo: conflictCombo2, action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")))
        try store.addCustomHotkey(CustomHotkey(name: "C4", combo: conflictCombo2, action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")))
        pumpRunLoop()
        let twoGroupCount = store.filteredConflictGroups(
            criteria: ShortcutFilterCriteria(query: ui.searchText, comboFilter: ui.comboFilter)
        ).count
        XCTAssertEqual(MainView.filterCountLabel(count: twoGroupCount, isConflicts: true), "2 conflicts")
        assertAllPickersValid(in: window.contentView, since: start)
    }

    func testFlow04_DirtyDraftProtectionAndExternalUpdateParity() async throws {
        let start = Date()
        let store = makeStore()
        await store.reloadAll()
        let ui = UIState()

        // 1. UIState dirty-draft gate intercepts entry & sidebar selection changes.
        let hk = CustomHotkey(
            name: "Script Hotkey",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_S), modifiers: [.control, .command]),
            action: HotkeyAction(kind: .shellScript, value: "echo hello")
        )
        try store.addCustomHotkey(hk)
        let customID = ShortcutEntry.id(forCustom: hk.id)
        let systemID = ShortcutEntry.id(forSystem: 79)

        ui.selectedEntryID = customID
        ui.hasUnsavedDetailEdits = true

        // Attempt row switch while dirty -> blocked by pendingNavigation.
        ui.requestSelectEntry(systemID)
        XCTAssertEqual(ui.selectedEntryID, customID)
        XCTAssertEqual(ui.pendingNavigation, .selectEntry(systemID))

        // Keep Editing preserves selection and dirty flag.
        ui.cancelPendingNavigation()
        XCTAssertNil(ui.pendingNavigation)
        XCTAssertEqual(ui.selectedEntryID, customID)
        XCTAssertTrue(ui.hasUnsavedDetailEdits)

        // Attempt sidebar switch while dirty -> blocked; Discard switches and bumps nonce.
        let nonceBefore = ui.discardDraftNonce
        ui.requestSelectSidebar(.custom)
        XCTAssertEqual(ui.sidebar, .all)
        XCTAssertEqual(ui.pendingNavigation, .selectSidebar(.custom))
        ui.confirmDiscardPendingNavigation()
        XCTAssertEqual(ui.sidebar, .custom)
        XCTAssertFalse(ui.hasUnsavedDetailEdits)
        XCTAssertEqual(ui.discardDraftNonce, nonceBefore + 1)

        // 2. CustomHotkeyDetailView initialized directly with every action kind never flashes .launchApp("") or emits Picker warnings.
        let kinds: [HotkeyAction] = [
            HotkeyAction(kind: .shellScript, value: "echo hi"),
            HotkeyAction(kind: .appleScript, value: "beep"),
            HotkeyAction(kind: .openURL, value: "https://example.com"),
            HotkeyAction(kind: .runShortcut, value: "Morning Routine"),
            HotkeyAction(kind: .launchApp, value: "com.example.Uninstalled")
        ]
        for action in kinds {
            let item = CustomHotkey(name: "Kind \(action.kind.rawValue)", combo: nil, action: action)
            try store.addCustomHotkey(item)
            let detailUI = UIState()
            let (detailWindow, _) = hostFlowWindow(
                CustomHotkeyDetailView(hotkey: item)
                    .environment(store)
                    .environment(detailUI),
                size: NSSize(width: 440, height: 520)
            )
            XCTAssertTrue(textFieldValues(in: detailWindow.contentView).contains(item.name))
            switch action.kind {
            case .shellScript, .appleScript:
                XCTAssertTrue(textViewValues(in: detailWindow.contentView).contains(action.value))
            case .openURL:
                XCTAssertTrue(textFieldValues(in: detailWindow.contentView).contains(action.value))
            case .launchApp, .runShortcut:
                break
            }
            XCTAssertFalse(detailUI.hasUnsavedDetailEdits)
            assertAllPickersValid(in: detailWindow.contentView, since: start)
            detailWindow.orderOut(nil)
        }

        // 3. AppMenuShortcutDetailView clean state + external update parity.
        let lockID = ShortcutEntry.id(forAppMenu: PreferenceDomains.global, title: "Lock Screen")
        let lockEntry = try XCTUnwrap(store.entry(id: lockID))
        let appMenuUI = UIState()
        let (appMenuWindow, _) = hostFlowWindow(
            AppMenuShortcutDetailView(entry: lockEntry)
                .environment(store)
                .environment(appMenuUI),
            size: NSSize(width: 440, height: 480)
        )
        defer { appMenuWindow.orderOut(nil) }

        XCTAssertFalse(appMenuUI.hasUnsavedDetailEdits)
        let fittingHeightBefore = appMenuWindow.contentView?.fittingSize.height ?? 0

        // External update while clean syncs silently without adding an external-update Reload banner.
        let updatedCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_L), modifiers: [.control, .option, .command])
        try await store.setAppMenuShortcut(domain: PreferenceDomains.global, menuTitle: "Lock Screen", combo: updatedCombo)
        pumpRunLoop()
        XCTAssertEqual(appMenuWindow.contentView?.fittingSize.height ?? 0, fittingHeightBefore, accuracy: 1)
        XCTAssertFalse(appMenuUI.hasUnsavedDetailEdits)
        assertAllPickersValid(in: appMenuWindow.contentView, since: start)
    }

    func testFlow05_InlineTogglePreservesSelectionAndUpdatesStore() async throws {
        let store = makeStore()
        await store.reloadAll()

        let hk = CustomHotkey(
            name: "Toggle Target",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_T), modifiers: [.control, .command]),
            action: HotkeyAction(kind: .shellScript, value: "echo toggle"),
            isEnabled: true
        )
        try store.addCustomHotkey(hk)

        let ui = UIState()
        ui.selectedEntryID = ShortcutEntry.id(forCustom: hk.id)
        let (window, _) = hostFlowWindow(
            MainView()
                .environment(store)
                .environment(ui)
        )
        defer { window.orderOut(nil) }

        var toggled = try XCTUnwrap(store.customHotkey(id: hk.id))
        toggled.isEnabled = false
        try store.updateCustomHotkey(toggled)
        pumpRunLoop()

        XCTAssertEqual(store.customHotkey(id: hk.id)?.isEnabled, false)
        XCTAssertEqual(ui.selectedEntryID, ShortcutEntry.id(forCustom: hk.id))

        try store.setSystemEnabled(id: 79, enabled: false)
        pumpRunLoop()
        XCTAssertEqual(store.entry(id: ShortcutEntry.id(forSystem: 79))?.isEnabled, false)
    }

    func testFlow06_SystemShortcutEditResetAndResync() async throws {
        let start = Date()
        let store = makeStore()
        await store.reloadAll()
        let ui = UIState()
        let sys79ID = ShortcutEntry.id(forSystem: 79)
        ui.selectedEntryID = sys79ID

        let (window, _) = hostFlowWindow(
            MainView()
                .environment(store)
                .environment(ui)
        )
        defer { window.orderOut(nil) }

        let customCombo = KeyCombo(keyCode: UInt16(kVK_F12), modifiers: [.option])
        try store.setSystemShortcut(id: 79, combo: customCombo, enabled: true)
        pumpRunLoop()

        XCTAssertEqual(store.entry(id: sys79ID)?.combo, customCombo)
        XCTAssertEqual(store.entry(id: sys79ID)?.isCustomized, true)

        try store.resetSystemShortcut(id: 79)
        pumpRunLoop()
        let reset = try XCTUnwrap(store.entry(id: sys79ID))
        XCTAssertFalse(reset.isCustomized)
        XCTAssertEqual(reset.combo, reset.defaultCombo)

        // Switching to another system entry resyncs cleanly.
        let sys64ID = ShortcutEntry.id(forSystem: 64)
        ui.selectedEntryID = sys64ID
        pumpRunLoop()
        XCTAssertEqual(ui.selectedEntryID, sys64ID)
        assertAllPickersValid(in: window.contentView, since: start)
    }

    func testFlow07_CustomHotkeyCRUDAndActionFeedbackIsolation() async throws {
        let start = Date()
        let store = makeStore()
        await store.reloadAll()
        let ui = UIState()

        let hkA = CustomHotkey(
            name: "Hotkey A",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.control, .command]),
            action: HotkeyAction(kind: .shellScript, value: "echo A")
        )
        let hkB = CustomHotkey(
            name: "Hotkey B",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_B), modifiers: [.control, .command]),
            action: HotkeyAction(kind: .shellScript, value: "echo B")
        )
        try store.addCustomHotkey(hkA)
        try store.addCustomHotkey(hkB)

        // Feedback for A is cleared when A disappears or switches away.
        store.lastActionFeedback = ActionFeedback(message: "Ran A", isError: false, hotkeyID: hkA.id)
        ui.sidebar = .custom
        ui.selectedEntryID = ShortcutEntry.id(forCustom: hkA.id)

        let (window, _) = hostFlowWindow(
            MainView()
                .environment(store)
                .environment(ui)
        )
        defer { window.orderOut(nil) }

        XCTAssertTrue(textViewValues(in: window.contentView).contains("echo A"))

        // Switch A -> B: A's onDisappear clears A's feedback.
        ui.selectedEntryID = ShortcutEntry.id(forCustom: hkB.id)
        pumpRunLoop()
        XCTAssertNil(store.lastActionFeedback)
        XCTAssertTrue(textViewValues(in: window.contentView).contains("echo B"))

        // If feedback belongs to B while A is disappearing (e.g. triggered from MenuBarView for B), A's onDisappear must NOT clear B's feedback.
        ui.selectedEntryID = ShortcutEntry.id(forCustom: hkA.id)
        pumpRunLoop()
        store.lastActionFeedback = ActionFeedback(message: "Ran B", isError: false, hotkeyID: hkB.id)
        ui.selectedEntryID = ShortcutEntry.id(forCustom: hkB.id)
        pumpRunLoop()
        XCTAssertEqual(store.lastActionFeedback?.message, "Ran B")

        // Deleting selected hotkey B reconciles selection to nil and clears B's feedback on disappear.
        try store.deleteCustomHotkey(id: hkB.id)
        pumpRunLoop()
        XCTAssertNil(ui.selectedEntryID)
        XCTAssertNil(store.lastActionFeedback)
        assertAllPickersValid(in: window.contentView, since: start)
    }

    func testFlow08_AppMenuCRUDAndUnknownDomainPickerFallback() async throws {
        let start = Date()
        let store = makeStore()
        await store.reloadAll()
        let ui = UIState()

        // Host NewAppMenuShortcutSheet with an unknown domain not in store.installedApps -> fallback tag prevents Picker warning.
        let unknownDomain = "com.example.UninstalledEditor"
        let (sheetWindow, _) = hostFlowWindow(
            NewAppMenuShortcutSheet(initialDomain: unknownDomain)
                .environment(store)
                .environment(ui),
            size: NSSize(width: 540, height: 420)
        )
        defer { sheetWindow.orderOut(nil) }
        XCTAssertFalse(store.installedApps.contains(where: { $0.bundleID == unknownDomain }))
        assertAllPickersValid(in: sheetWindow.contentView, since: start)

        // Create, rename, and delete app menu shortcut; SidebarView falls back when domain empties.
        ui.sidebar = .appMenuDomain(unknownDomain)
        let (mainWindow, _) = hostFlowWindow(
            MainView()
                .environment(store)
                .environment(ui)
        )
        defer { mainWindow.orderOut(nil) }

        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_P), modifiers: [.control, .command])
        try await store.setAppMenuShortcut(domain: unknownDomain, menuTitle: "Export PDF", combo: combo)
        ui.selectedEntryID = ShortcutEntry.id(forAppMenu: unknownDomain, title: "Export PDF")
        pumpRunLoop()
        XCTAssertEqual(ui.sidebar, .appMenuDomain(unknownDomain))
        XCTAssertEqual(entriesTableView(in: mainWindow.contentView)?.numberOfRows, 1)

        try await store.setAppMenuShortcut(
            domain: unknownDomain,
            menuTitle: "Export as PDF",
            combo: combo,
            replacing: "Export PDF"
        )
        ui.selectedEntryID = ShortcutEntry.id(forAppMenu: unknownDomain, title: "Export as PDF")
        pumpRunLoop()
        XCTAssertNotNil(store.entry(id: ShortcutEntry.id(forAppMenu: unknownDomain, title: "Export as PDF")))

        try await store.removeAppMenuShortcut(domain: unknownDomain, menuTitle: "Export as PDF")
        pumpRunLoop()
        XCTAssertEqual(ui.sidebar, .appMenusAll)
        XCTAssertNil(ui.selectedEntryID)
        assertAllPickersValid(in: mainWindow.contentView, since: start)
    }

    func testFlow09_ConflictsEndToEndResolution() async throws {
        let store = makeStore()
        await store.reloadAll()
        let sharedCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_G), modifiers: [.control, .command])
        let hk1 = CustomHotkey(name: "Conflict One", combo: sharedCombo, action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal"))
        let hk2 = CustomHotkey(name: "Conflict Two", combo: sharedCombo, action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder"))
        try store.addCustomHotkey(hk1)
        try store.addCustomHotkey(hk2)

        let ui = UIState()
        ui.sidebar = .conflicts
        ui.selectedEntryID = ShortcutEntry.id(forCustom: hk1.id)

        let (window, _) = hostFlowWindow(
            MainView()
                .environment(store)
                .environment(ui)
        )
        defer { window.orderOut(nil) }

        XCTAssertEqual(store.conflictGroups.count, 1)
        XCTAssertEqual(ui.selectedEntryID, ShortcutEntry.id(forCustom: hk1.id))
        XCTAssertEqual(MainView.filterCountLabel(count: store.conflictGroups.count, isConflicts: true), "1 conflict")

        // Resolve conflict by deleting hk1 -> stale selection clears.
        try store.deleteCustomHotkey(id: hk1.id)
        pumpRunLoop()
        XCTAssertTrue(store.conflictGroups.isEmpty)
        XCTAssertNil(ui.selectedEntryID)
    }

    func testFlow10_MenuBarViewSearchMorePauseAndIndependentBanners() async throws {
        let store = makeStore()
        await store.reloadAll()
        for i in 0..<8 {
            try store.addCustomHotkey(CustomHotkey(
                name: "MB Hotkey \(i)",
                combo: KeyCombo(keyCode: UInt16(kVK_ANSI_A + i), modifiers: [.control, .option, .command]),
                action: HotkeyAction(kind: .shellScript, value: "echo \(i)")
            ))
        }

        let ui = UIState()
        ui.selectedEntryID = ShortcutEntry.id(forSystem: 79)

        let (sparseMenuWindow, _) = hostFlowWindow(
            MenuBarView()
                .environment(store)
                .environment(ui),
            size: NSSize(width: 360, height: 480),
            sizingOptions: [.intrinsicContentSize]
        )
        let baseHeight = sparseMenuWindow.contentView?.fittingSize.height ?? 0
        sparseMenuWindow.orderOut(nil)

        // Setting backgroundError increases height; setting lastActionFeedback as well renders independently (not else if) and increases height further.
        store.backgroundError = PresentableError(title: "Sync Error", message: "Background preference sync failed")
        let (errorOnlyWindow, _) = hostFlowWindow(
            MenuBarView()
                .environment(store)
                .environment(ui),
            size: NSSize(width: 360, height: 520),
            sizingOptions: [.intrinsicContentSize]
        )
        let errorOnlyHeight = errorOnlyWindow.contentView?.fittingSize.height ?? 0
        errorOnlyWindow.orderOut(nil)
        XCTAssertGreaterThan(errorOnlyHeight, baseHeight)

        store.lastActionFeedback = ActionFeedback(message: "Ran MB Hotkey 0", isError: false, hotkeyID: store.customHotkeys.first?.id)
        let (bothBannersWindow, _) = hostFlowWindow(
            MenuBarView()
                .environment(store)
                .environment(ui),
            size: NSSize(width: 360, height: 560),
            sizingOptions: [.intrinsicContentSize]
        )
        let bothBannersHeight = bothBannersWindow.contentView?.fittingSize.height ?? 0
        bothBannersWindow.orderOut(nil)
        XCTAssertGreaterThan(bothBannersHeight, errorOnlyHeight, "MenuBarView must render lastActionFeedback independently of backgroundError")

        // Verify customHotkeysPaused surfaces in MainView's bottom status bar and syncs with GeneralSettingsTab.
        store.customHotkeysPaused = true
        let (mainPaused, _) = hostFlowWindow(
            MainView()
                .environment(store)
                .environment(ui),
            styleMask: [.titled, .closable, .resizable]
        )
        let pausedTableHeight = tableScrollHeight(in: mainPaused.contentView)
        XCTAssertTrue(
            windowHasAccessibilityLabel("Resume custom global hotkeys", in: mainPaused),
            "PausedHotkeysStatusBar should appear at the bottom of MainView when customHotkeysPaused is true"
        )
        mainPaused.orderOut(nil)

        store.customHotkeysPaused = false
        let (mainResumed, _) = hostFlowWindow(
            MainView()
                .environment(store)
                .environment(ui),
            styleMask: [.titled, .closable, .resizable]
        )
        let resumedTableHeight = tableScrollHeight(in: mainResumed.contentView)
        XCTAssertFalse(
            windowHasAccessibilityLabel("Resume custom global hotkeys", in: mainResumed),
            "PausedHotkeysStatusBar should disappear when customHotkeysPaused is false"
        )
        mainResumed.orderOut(nil)
        XCTAssertEqual(
            resumedTableHeight - pausedTableHeight,
            27,
            accuracy: 2.5,
            "PausedHotkeysStatusBar (26pt + 1pt Divider) should occupy exact bottom status bar height"
        )

        let (generalSettingsWindow, _) = hostFlowWindow(
            GeneralSettingsTab()
                .environment(store),
            size: NSSize(width: 580, height: 500)
        )
        defer { generalSettingsWindow.orderOut(nil) }
        let pauseSwitch = try XCTUnwrap(
            allSubviews(in: generalSettingsWindow.contentView)
                .compactMap { $0 as? NSSwitch }
                .first(where: { $0.accessibilityLabel() == "Pause custom global hotkeys" })
        )
        XCTAssertEqual(pauseSwitch.state, .off)
        pauseSwitch.state = .on
        _ = pauseSwitch.sendAction(pauseSwitch.action, to: pauseSwitch.target)
        pumpRunLoop()
        XCTAssertTrue(store.customHotkeysPaused, "Toggling Pause custom global hotkeys in GeneralSettingsTab must update ShortcutStore")
        pauseSwitch.state = .off
        _ = pauseSwitch.sendAction(pauseSwitch.action, to: pauseSwitch.target)
        pumpRunLoop()
        XCTAssertFalse(store.customHotkeysPaused)
    }

    func testFlow11_ProfileImportWarningsBannerAndBackupRestore() async throws {
        let store = makeStore()
        await store.reloadAll()
        let ui = UIState()

        let (mainWindow, _) = hostFlowWindow(
            MainView()
                .environment(store)
                .environment(ui)
        )
        defer { mainWindow.orderOut(nil) }

        let baselineHeight = tableScrollHeight(in: mainWindow.contentView)

        let profile = ShortcutProfile(
            system: [],
            appMenus: [
                ShortcutProfile.AppMenuItem(domain: "com.apple.Safari", menuTitle: "Show Inspector", keyEquivalent: "~@i"),
                ShortcutProfile.AppMenuItem(domain: "com.apple.universalaccess", menuTitle: "Blocked", keyEquivalent: "@b")
            ],
            custom: []
        )
        try await store.applyImport(profile)
        pumpRunLoop()

        XCTAssertFalse(store.lastImportWarnings.isEmpty)
        XCTAssertLessThan(tableScrollHeight(in: mainWindow.contentView), baselineHeight, "Import warnings banner must appear above table")

        store.lastImportWarnings = []
        pumpRunLoop()
        XCTAssertEqual(tableScrollHeight(in: mainWindow.contentView), baselineHeight, accuracy: 1)

        // Select newly imported Safari shortcut, then restore initial backup -> stale selection reconciled to nil.
        let importedID = ShortcutEntry.id(forAppMenu: "com.apple.Safari", title: "Show Inspector")
        ui.selectedEntryID = importedID
        let initialBackup = try XCTUnwrap(store.backups.last)
        try await store.restore(initialBackup)
        pumpRunLoop()
        XCTAssertNil(store.entry(id: importedID))
        XCTAssertNil(ui.selectedEntryID)
    }

    func testFlow12_ReloadAllBackgroundErrorAndPickerEmptyStates() async throws {
        let store = makeStore()
        await store.reloadAll()
        let ui = UIState()

        let tempHotkey = CustomHotkey(
            name: "Ephemeral",
            combo: nil,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
        )
        try store.addCustomHotkey(tempHotkey)
        ui.selectedEntryID = ShortcutEntry.id(forCustom: tempHotkey.id)
        ui.hasUnsavedDetailEdits = true

        let (mainWindow, _) = hostFlowWindow(
            MainView()
                .environment(store)
                .environment(ui)
        )
        defer { mainWindow.orderOut(nil) }

        let heightBeforeError = tableScrollHeight(in: mainWindow.contentView)
        store.backgroundError = PresentableError(title: "Reload Failed", message: "Corrupted custom hotkeys file")
        pumpRunLoop()
        XCTAssertLessThan(tableScrollHeight(in: mainWindow.contentView), heightBeforeError)

        store.backgroundError = nil
        pumpRunLoop()
        XCTAssertEqual(tableScrollHeight(in: mainWindow.contentView), heightBeforeError, accuracy: 1)

        // Simulate external deletion on disk + reloadAll() -> stale selectedEntryID and dirty flag cleared.
        try store.storage.save([])
        await store.reloadAll()
        pumpRunLoop()
        XCTAssertNil(ui.selectedEntryID)
        XCTAssertFalse(ui.hasUnsavedDetailEdits)

        // RunningAppMenuPickerSheet for non-running bundle mounts cleanly without Picker warnings.
        let start = Date()
        let (pickerWindow, _) = hostFlowWindow(
            RunningAppMenuPickerSheet(bundleID: "com.example.NotRunningApp") { _ in },
            size: NSSize(width: 520, height: 420)
        )
        defer { pickerWindow.orderOut(nil) }
        pumpRunLoop(seconds: 0.25)
        assertAllPickersValid(in: pickerWindow.contentView, since: start)
    }

    func testFlow13_AppDelegateWindowPredicatesNavigationProtectionAndFormValidation() async throws {
        // 1. AppDelegate.isRegularNonMainWindow predicates
        let settingsWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        settingsWindow.identifier = NSUserInterfaceItemIdentifier("com_apple_SwiftUI_Settings_window")
        XCTAssertTrue(AppDelegate.isRegularNonMainWindow(settingsWindow))

        let mainWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        mainWindow.identifier = NSUserInterfaceItemIdentifier("main-AppWindow-1")
        XCTAssertFalse(AppDelegate.isRegularNonMainWindow(mainWindow))

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.titled, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        XCTAssertFalse(AppDelegate.isRegularNonMainWindow(panel))

        let borderless = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        XCTAssertFalse(AppDelegate.isRegularNonMainWindow(borderless))

        let floating = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        floating.level = .floating
        XCTAssertFalse(AppDelegate.isRegularNonMainWindow(floating))

        XCTAssertFalse(AppDelegate.isRegularNonMainWindow(
            isPanel: false, isSheet: true, hasSheetParent: false,
            styleMask: [.titled], level: .normal, identifier: "settings"
        ))
        XCTAssertFalse(AppDelegate.isRegularNonMainWindow(
            isPanel: false, isSheet: false, hasSheetParent: true,
            styleMask: [.titled], level: .normal, identifier: "settings"
        ))

        // 2. UIState.requestNavigate protects unsaved detail edits
        let ui = UIState()
        ui.sidebar = .custom
        ui.selectedEntryID = "custom.123"
        ui.searchText = "filter"
        ui.hasUnsavedDetailEdits = true

        ui.requestNavigate(sidebar: .conflicts, selecting: nil, clearFilters: true)
        XCTAssertEqual(ui.sidebar, .custom)
        XCTAssertEqual(ui.selectedEntryID, "custom.123")
        XCTAssertEqual(ui.searchText, "filter")
        XCTAssertTrue(ui.hasUnsavedDetailEdits)
        XCTAssertEqual(ui.pendingNavigation, .navigate(sidebar: .conflicts, entryID: nil, clearFilters: true))

        ui.cancelPendingNavigation()
        XCTAssertNil(ui.pendingNavigation)
        XCTAssertTrue(ui.hasUnsavedDetailEdits)

        let nonceBefore = ui.discardDraftNonce
        ui.requestNavigate(sidebar: .all, selecting: "system.79", clearFilters: true)
        ui.confirmDiscardPendingNavigation()
        XCTAssertEqual(ui.sidebar, .all)
        XCTAssertEqual(ui.selectedEntryID, "system.79")
        XCTAssertEqual(ui.searchText, "")
        XCTAssertFalse(ui.hasUnsavedDetailEdits)
        XCTAssertEqual(ui.discardDraftNonce, nonceBefore + 1)

        // 3. CustomHotkeyFormValidation inline validation (URL + control/bidi characters)
        let blockedAppURL = CustomHotkey(
            name: "Bad URL",
            combo: nil,
            action: HotkeyAction(kind: .openURL, value: "/Applications/Safari.app")
        )
        XCTAssertNotNil(CustomHotkeyFormValidation.actionValidationError(for: blockedAppURL.action))
        XCTAssertFalse(CustomHotkeyFormValidation.canSave(blockedAppURL))

        let blockedSchemeURL = CustomHotkey(
            name: "Bad Scheme",
            combo: nil,
            action: HotkeyAction(kind: .openURL, value: "javascript:alert(1)")
        )
        XCTAssertNotNil(CustomHotkeyFormValidation.actionValidationError(for: blockedSchemeURL.action))
        XCTAssertFalse(CustomHotkeyFormValidation.canSave(blockedSchemeURL))

        let bidiName = CustomHotkey(
            name: "Evil\u{202E}Name",
            combo: nil,
            action: HotkeyAction(kind: .openURL, value: "https://example.com")
        )
        XCTAssertNotNil(CustomHotkeyFormValidation.nameValidationError(for: bidiName.name))
        XCTAssertFalse(CustomHotkeyFormValidation.canSave(bidiName))

        let validDoc = CustomHotkey(
            name: "Notes PDF",
            combo: nil,
            action: HotkeyAction(kind: .openURL, value: "~/Documents/Notes.pdf")
        )
        XCTAssertNil(CustomHotkeyFormValidation.actionValidationError(for: validDoc.action))
        XCTAssertTrue(CustomHotkeyFormValidation.canSave(validDoc))

        // 4. AppMenuShortcutFormValidation filters TCC-protected domains & rejects empty '>' segments
        let apps = [
            AppInfo(bundleID: "com.apple.Safari", name: "Safari", url: URL(fileURLWithPath: "/Applications/Safari.app")),
            AppInfo(bundleID: "com.apple.Music", name: "Music", url: URL(fileURLWithPath: "/System/Applications/Music.app")),
            AppInfo(bundleID: "com.apple.Photos", name: "Photos", url: URL(fileURLWithPath: "/System/Applications/Photos.app")),
            AppInfo(bundleID: "com.apple.universalaccess", name: "Universal Access", url: URL(fileURLWithPath: "/System/Applications/Utilities"))
        ]
        XCTAssertEqual(AppMenuShortcutFormValidation.selectableApps(from: apps).map(\.bundleID), ["com.apple.Safari"])
        XCTAssertNotNil(AppMenuShortcutFormValidation.menuTitleValidationError(menuTitle: "File > ", useFullPath: true))
        XCTAssertNotNil(AppMenuShortcutFormValidation.menuTitleValidationError(menuTitle: "Zoom\n", useFullPath: false))
        XCTAssertNil(AppMenuShortcutFormValidation.menuTitleValidationError(menuTitle: "File>Export…", useFullPath: true))
    }

    func testFlow14_HotkeyRegistrationErrorsVisibleAndMenuBarDismissCallback() async throws {
        @MainActor
        final class DuplicateFailingHotKeyRegistry: HotKeyRegistering {
            private var activeByToken: [UInt32: KeyCombo] = [:]
            private var nextToken: UInt32 = 1

            func register(_ combo: KeyCombo, handler: @escaping () -> Void) throws -> UInt32 {
                if activeByToken.values.contains(combo) {
                    throw HotKeyCenter.RegistrationError.alreadyRegisteredInApp
                }
                let token = nextToken
                nextToken += 1
                activeByToken[token] = combo
                return token
            }

            func unregister(_ token: UInt32) {
                activeByToken.removeValue(forKey: token)
            }
        }

        let registry = DuplicateFailingHotKeyRegistry()
        let store = ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: InMemoryPreferencesBackend.seededBaseline(),
            liveHotkeys: true,
            hotKeyRegistry: registry,
            userDefaults: testDefaults
        )
        await store.reloadAll()

        let dupCombo = KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: [.control, .option])
        let hk1 = CustomHotkey(name: "Esc One", combo: dupCombo, action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal"))
        let hk2 = CustomHotkey(name: "Esc Two", combo: dupCombo, action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder"))
        try store.addCustomHotkey(hk1)
        try store.addCustomHotkey(hk2)

        XCTAssertNil(store.hotkeyErrors[hk1.id])
        XCTAssertNotNil(store.hotkeyErrors[hk2.id])

        let ui = UIState()
        let (mainWindow, _) = hostFlowWindow(
            MainView()
                .environment(store)
                .environment(ui)
        )
        defer { mainWindow.orderOut(nil) }

        let mainTable = try XCTUnwrap(entriesTableView(in: mainWindow.contentView))
        XCTAssertGreaterThanOrEqual(mainTable.numberOfRows, 2)

        // MenuBarView hosts registration error icon cleanly without exceeding 360x560 layout budget
        var dismissCount = 0
        let menuHost = NSHostingView(
            rootView: MenuBarView(onDismiss: { dismissCount += 1 })
                .environment(store)
                .environment(ui)
        )
        let menuSize = menuHost.fittingSize
        XCTAssertEqual(menuSize.width, 360, accuracy: 1)
        XCTAssertLessThanOrEqual(menuSize.height, 560)
        XCTAssertEqual(dismissCount, 0)

        // AppDelegate.openSettingsWindowAction & showSettingsWindow invoke registered action
        let previousSettingsAction = AppDelegate.openSettingsWindowAction
        defer { AppDelegate.openSettingsWindowAction = previousSettingsAction }
        var settingsOpened = 0
        AppDelegate.registerOpenSettingsWindowAction { settingsOpened += 1 }
        AppDelegate.showSettingsWindow()
        XCTAssertEqual(settingsOpened, 1)
    }

    func testFlow15_BackupManagementInspectorDiffAndDeleteCopy() async throws {
        let start = Date()
        let store = makeStore()
        await store.reloadAll()

        // 1. Trigger initial baseline, manual snapshot, automatic snapshot, and damaged folder
        try store.setSystemShortcut(id: 64, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]), enabled: true)
        try await store.createBackup(reason: "Manual checkpoint")
        try store.addCustomHotkey(CustomHotkey(
            name: "Script Action",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .shellScript, value: "echo hello\necho world")
        ))
        _ = try store.backupManager.createSnapshot(reason: "Before edit", kind: .automatic)

        let damagedDir = store.backupManager.directory.appendingPathComponent("damaged-snapshot", isDirectory: true)
        try FileManager.default.createDirectory(at: damagedDir, withIntermediateDirectories: true)
        try Data("bad".utf8).write(to: damagedDir.appendingPathComponent(BackupManager.fileName))
        store.refreshBackups()

        XCTAssertEqual(store.backups.count, 3)
        XCTAssertEqual(store.corruptedBackups.count, 1)

        // 2. Host BackupsSettingsTab with all snapshot kinds + Damaged Snapshots section
        let (backupsWindow, _) = hostFlowWindow(
            BackupsSettingsTab(presentedError: .constant(nil))
                .environment(store),
            size: NSSize(width: 660, height: 480)
        )
        defer { backupsWindow.orderOut(nil) }
        assertAllPickersValid(in: backupsWindow.contentView, since: start)

        // 3. Host BackupInspectorSheet for automatic snapshot containing multi-line custom hotkey
        let newestSnapshot = try XCTUnwrap(store.backups.first)
        let (inspectorWindow, _) = hostFlowWindow(
            BackupInspectorSheet(backup: newestSnapshot, onCompare: { _ in }, onRestore: { _ in })
                .environment(store),
            size: NSSize(width: 640, height: 480)
        )
        defer { inspectorWindow.orderOut(nil) }
        assertAllPickersValid(in: inspectorWindow.contentView, since: start)

        // 4. Host BackupDiffSheet comparing baseline vs current live and baseline vs newest snapshot
        let baselineSnapshot = try XCTUnwrap(store.backups.first { $0.kind == .baseline })
        let (diffWindow, _) = hostFlowWindow(
            BackupDiffSheet(initialBaselineID: baselineSnapshot.id, initialTarget: .currentLive)
                .environment(store),
            size: NSSize(width: 680, height: 480)
        )
        defer { diffWindow.orderOut(nil) }
        assertAllPickersValid(in: diffWindow.contentView, since: start)

        // 5. Verify escalated delete confirmation copy and restore confirmation message
        let manualSnapshot = try XCTUnwrap(store.backups.first { $0.kind == .manual })
        let standardCopy = BackupsSettingsTab.deleteConfirmationCopy(for: manualSnapshot, validBackupCount: 3)
        XCTAssertEqual(standardCopy.title, "Delete Snapshot?")
        XCTAssertTrue(standardCopy.message.contains("Manual checkpoint"))

        let baselineOnlyCopy = BackupsSettingsTab.deleteConfirmationCopy(for: baselineSnapshot, validBackupCount: 3)
        XCTAssertEqual(baselineOnlyCopy.title, "Delete Original Baseline Snapshot?")
        XCTAssertTrue(baselineOnlyCopy.message.contains("before Shortcut Manager's first change"))

        let lastNonBaselineCopy = BackupsSettingsTab.deleteConfirmationCopy(for: manualSnapshot, validBackupCount: 1)
        XCTAssertEqual(lastNonBaselineCopy.title, "Delete Last Remaining Snapshot?")
        XCTAssertTrue(lastNonBaselineCopy.message.contains("No valid backup snapshots will remain"))

        let lastAndBaselineCopy = BackupsSettingsTab.deleteConfirmationCopy(for: baselineSnapshot, validBackupCount: 1)
        XCTAssertEqual(lastAndBaselineCopy.title, "Delete Last Remaining Snapshot?")
        XCTAssertTrue(lastAndBaselineCopy.message.contains("No valid backup snapshots will remain"))
        XCTAssertTrue(lastAndBaselineCopy.message.contains("before Shortcut Manager's first change"))

        let restoreCopy = BackupsSettingsTab.restoreConfirmationMessage(for: baselineSnapshot)
        XCTAssertTrue(restoreCopy.contains("system shortcuts"))
        XCTAssertTrue(restoreCopy.contains("app menu shortcuts"))
        XCTAssertTrue(restoreCopy.contains("custom global hotkeys"))
    }

    func testFlow16_ImportDisabledOnNoOpDiffDirtyDraftSearchGuardAndStaleTestTask() async throws {
        let store = makeStore()
        await store.reloadAll()

        // 1. ImportProfileSheet disables "Apply Import" when all changes are .skipped / .unchanged
        let noOpProfile = ShortcutProfile(
            appMenus: [
                .init(domain: "com.apple.TextEdit", menuTitle: "Bad Prefix", keyEquivalent: "?k"),
                .init(domain: PreferenceDomains.global, menuTitle: "Lock Screen", keyEquivalent: "@\u{238b}")
            ]
        )
        let profileURL = tempDir.appendingPathComponent("noop-profile.json")
        try ProfileCodec.encode(noOpProfile).write(to: profileURL)
        XCTAssertNoThrow(try ProfileCodec.decode(fileURL: profileURL))

        let previewChanges = store.previewImport(noOpProfile)
        XCTAssertFalse(previewChanges.isEmpty)
        XCTAssertTrue(previewChanges.contains { $0.kind == .skipped })
        XCTAssertTrue(previewChanges.contains { $0.kind == .unchanged })
        XCTAssertTrue(previewChanges.allSatisfy { $0.kind == .skipped || $0.kind == .unchanged })
        XCTAssertFalse(ImportProfileSheet.hasApplicableChanges(in: previewChanges))

        let importHost = NSHostingView(rootView: ImportProfileSheet(fileURL: profileURL).environment(store))
        importHost.frame = NSRect(origin: .zero, size: NSSize(width: 660, height: 480))
        let importWindow = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: NSSize(width: 660, height: 480)),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        importWindow.contentView = importHost
        importWindow.setContentSize(NSSize(width: 660, height: 480))
        importWindow.orderBack(nil)
        importWindow.layoutIfNeeded()
        importWindow.displayIfNeeded()
        defer { importWindow.orderOut(nil) }
        for _ in 0..<10 {
            pumpRunLoop(seconds: 0.08)
            try await Task.sleep(for: .milliseconds(40))
            if allSubviews(in: importWindow.contentView).contains(where: { $0 is NSTableView }) {
                break
            }
        }
        importWindow.layoutIfNeeded()
        importWindow.displayIfNeeded()

        XCTAssertNotNil(
            allSubviews(in: importWindow.contentView).compactMap { $0 as? NSTableView }.first,
            "ImportProfileSheet should have finished loading and rendered ImportChangesTable. Subviews: \(allSubviews(in: importWindow.contentView).map(\.className))"
        )

        // When Apply Import is disabled vs enabled, verify via AXUIElement on this process if available,
        // and verify footer renders both Cancel and Apply Import buttons after loading completes.
        let disabledFooterFocusRings = focusRingFrames(in: importWindow.contentView)
            .filter { $0.minY >= 400 }
        XCTAssertEqual(disabledFooterFocusRings.count, 2)
        XCTAssertTrue(store.backups.isEmpty, "No-op import preview must not create any backup")

        // Contrast with an applicable profile -> Apply Import becomes enabled
        let applicableProfile = ShortcutProfile(
            appMenus: [.init(domain: "com.apple.Safari", menuTitle: "Show Bookmarks", keyEquivalent: "@$b")]
        )
        XCTAssertTrue(ImportProfileSheet.hasApplicableChanges(in: store.previewImport(applicableProfile)))
        let applicableURL = tempDir.appendingPathComponent("applicable-profile.json")
        try ProfileCodec.encode(applicableProfile).write(to: applicableURL)
        XCTAssertNoThrow(try ProfileCodec.decode(fileURL: applicableURL))
        let applicableHost = NSHostingView(rootView: ImportProfileSheet(fileURL: applicableURL).environment(store))
        applicableHost.frame = NSRect(origin: .zero, size: NSSize(width: 660, height: 480))
        let applicableWindow = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: NSSize(width: 660, height: 480)),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        applicableWindow.contentView = applicableHost
        applicableWindow.setContentSize(NSSize(width: 660, height: 480))
        applicableWindow.orderBack(nil)
        applicableWindow.layoutIfNeeded()
        applicableWindow.displayIfNeeded()
        defer { applicableWindow.orderOut(nil) }
        for _ in 0..<10 {
            pumpRunLoop(seconds: 0.08)
            try await Task.sleep(for: .milliseconds(40))
            if allSubviews(in: applicableWindow.contentView).contains(where: { $0 is NSTableView }) {
                break
            }
        }
        applicableWindow.layoutIfNeeded()
        applicableWindow.displayIfNeeded()

        XCTAssertNotNil(
            allSubviews(in: applicableWindow.contentView).compactMap { $0 as? NSTableView }.first,
            "Applicable ImportProfileSheet should have finished loading and rendered ImportChangesTable"
        )
        let enabledFooterFocusRings = focusRingFrames(in: applicableWindow.contentView)
            .filter { $0.minY >= 400 }
        XCTAssertEqual(enabledFooterFocusRings.count, 2, "Applicable import must render Apply Import alongside Cancel")

        func findAXButtonEnabled(titled targetTitle: String, inTitle windowTitle: String) -> Bool? {
            let appAX = AXUIElementCreateApplication(getpid())
            var windowsRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(appAX, kAXWindowsAttribute as CFString, &windowsRef) == .success,
                  let windows = windowsRef as? [AXUIElement] else { return nil }
            func search(_ el: AXUIElement) -> Bool? {
                var roleRef: CFTypeRef?
                var titleRef: CFTypeRef?
                _ = AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleRef)
                _ = AXUIElementCopyAttributeValue(el, kAXTitleAttribute as CFString, &titleRef)
                if (roleRef as? String) == (kAXButtonRole as String),
                   (titleRef as? String) == targetTitle {
                    var enabledRef: CFTypeRef?
                    if AXUIElementCopyAttributeValue(el, kAXEnabledAttribute as CFString, &enabledRef) == .success,
                       let enabled = enabledRef as? Bool {
                        return enabled
                    }
                }
                var childrenRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenRef) == .success,
                   let children = childrenRef as? [AXUIElement] {
                    for child in children {
                        if let found = search(child) { return found }
                    }
                }
                return nil
            }
            for win in windows {
                if let result = search(win) { return result }
            }
            _ = windowTitle
            return nil
        }
        if let disabledAXState = findAXButtonEnabled(titled: "Apply Import", inTitle: "") {
            XCTAssertFalse(disabledAXState, "Apply Import AXEnabled must be false for skipped/unchanged-only profile")
        }
        importWindow.orderOut(nil)
        if let enabledAXState = findAXButtonEnabled(titled: "Apply Import", inTitle: "") {
            XCTAssertTrue(enabledAXState, "Apply Import AXEnabled must be true for applicable profile")
        }

        // 2. Dirty draft preserved across search/comboFilter hiding when selected entry still exists in store
        let hk = CustomHotkey(
            name: "Keep My Draft",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .shellScript, value: "echo keep")
        )
        try store.addCustomHotkey(hk)
        let hkID = ShortcutEntry.id(forCustom: hk.id)

        let ui = UIState()
        ui.selectedEntryID = hkID
        let (mainWindow, _) = hostFlowWindow(
            MainView()
                .environment(store)
                .environment(ui)
        )
        defer { mainWindow.orderOut(nil) }

        ui.hasUnsavedDetailEdits = true
        ui.searchText = "zzz_definitely_hides_selected"
        pumpRunLoop()
        XCTAssertEqual(ui.selectedEntryID, hkID, "Filtering must not drop a dirty selected entry that still exists")
        XCTAssertTrue(ui.hasUnsavedDetailEdits, "Filtering must preserve hasUnsavedDetailEdits")

        ui.comboFilter = KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.control, .option, .command])
        pumpRunLoop()
        XCTAssertEqual(ui.selectedEntryID, hkID)
        XCTAssertTrue(ui.hasUnsavedDetailEdits)

        // When the entry is actually removed from store, reconciliation still clears stale selection & dirty flag
        try store.deleteCustomHotkey(id: hk.id)
        pumpRunLoop()
        XCTAssertNil(ui.selectedEntryID)
        XCTAssertFalse(ui.hasUnsavedDetailEdits)

        // 3. Cancelled or deleted-entry ShortcutStore.run task does not overwrite lastActionFeedback
        let slowHK = CustomHotkey(
            name: "Slow Script",
            combo: nil,
            action: HotkeyAction(kind: .shellScript, value: "sleep 1; echo stale")
        )
        try store.addCustomHotkey(slowHK)
        store.lastActionFeedback = nil

        let cancelledTask = Task {
            await store.run(slowHK.action, hotkeyID: slowHK.id)
        }
        cancelledTask.cancel()
        await cancelledTask.value
        XCTAssertNil(store.lastActionFeedback, "Cancelled testTask must not populate lastActionFeedback")

        // Deleting target hotkey before completion also suppresses stale feedback
        let deletedTargetTask = Task {
            await store.run(HotkeyAction(kind: .shellScript, value: "sleep 0.2; echo ghost"), hotkeyID: slowHK.id)
        }
        try store.deleteCustomHotkey(id: slowHK.id)
        await deletedTargetTask.value
        XCTAssertNil(store.lastActionFeedback, "Deleted hotkey task must not populate lastActionFeedback")

        // 4. Delete error guards keep ui.hasUnsavedDetailEdits true when delete throws, and clear only on success
        let failingBackend = InMemoryPreferencesBackend.seededBaseline(failingSynchronizeDomains: ["com.apple.Safari"])
        let deleteTestStore = makeStore(backend: failingBackend)
        await deleteTestStore.reloadAll()
        try await deleteTestStore.setAppMenuShortcut(
            domain: "com.apple.TextEdit",
            menuTitle: "Zoom",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.command])
        )
        let deleteUI = UIState()
        deleteUI.hasUnsavedDetailEdits = true

        // Inject failing domain before delete -> throws -> hasUnsavedDetailEdits must stay true
        failingBackend.setFailingSynchronizeDomains(["com.apple.TextEdit"])
        let appMenuDeleteErr = await AppMenuShortcutDetailView.performDelete(
            domain: "com.apple.TextEdit",
            menuTitle: "Zoom",
            store: deleteTestStore,
            ui: deleteUI
        )
        XCTAssertNotNil(appMenuDeleteErr)
        XCTAssertTrue(deleteUI.hasUnsavedDetailEdits, "Failed AppMenu delete must NOT clear hasUnsavedDetailEdits")

        // Clear failing domain -> delete succeeds -> hasUnsavedDetailEdits becomes false
        failingBackend.setFailingSynchronizeDomains([])
        let appMenuDeleteOK = await AppMenuShortcutDetailView.performDelete(
            domain: "com.apple.TextEdit",
            menuTitle: "Zoom",
            store: deleteTestStore,
            ui: deleteUI
        )
        XCTAssertNil(appMenuDeleteOK)
        XCTAssertFalse(deleteUI.hasUnsavedDetailEdits, "Successful AppMenu delete must clear hasUnsavedDetailEdits")

        // CustomHotkey delete error when storage is corrupted preserves hasUnsavedDetailEdits
        let hkToDelete = CustomHotkey(
            name: "Delete Guard HK",
            combo: nil,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
        )
        try deleteTestStore.addCustomHotkey(hkToDelete)
        try Data("{ corrupted".utf8).write(to: deleteTestStore.storage.fileURL)
        await deleteTestStore.reloadAll()
        deleteUI.hasUnsavedDetailEdits = true

        let customDeleteErr = CustomHotkeyDetailView.performDelete(id: hkToDelete.id, store: deleteTestStore, ui: deleteUI)
        XCTAssertNotNil(customDeleteErr)
        XCTAssertTrue(deleteUI.hasUnsavedDetailEdits, "Failed CustomHotkey delete must NOT clear hasUnsavedDetailEdits")
    }

    func testFlow17_ScriptGuardLivePolicyReviewBannersAndMenuBarDisabledFooter() async throws {
        let start = Date()
        let store = makeStore()
        await store.reloadAll()

        let blockedItem = CustomHotkey(
            name: "Blocked Target",
            combo: nil,
            action: HotkeyAction(kind: .openURL, value: "terminal:")
        )
        let guardedScript = CustomHotkey(
            name: "Imported Shell",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_D), modifiers: [.control, .option, .command]),
            action: HotkeyAction(kind: .shellScript, value: "echo line1\necho line2"),
            isEnabled: true
        )
        let missingApp = CustomHotkey(
            name: "Missing App",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_M), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .launchApp, value: "com.example.DefinitelyMissingApp"),
            isEnabled: true
        )

        let profile = ShortcutProfile(custom: [blockedItem, guardedScript, missingApp])
        let profileURL = tempDir.appendingPathComponent("guard-flow.json")
        try ProfileCodec.encode(profile).write(to: profileURL)

        // 1. ImportProfileSheet hosts cleanly with only .environment(store)
        let (importWindow, _) = hostFlowWindow(
            ImportProfileSheet(fileURL: profileURL)
                .environment(store),
            size: NSSize(width: 660, height: 480)
        )
        try await Task.sleep(for: .milliseconds(200))
        pumpRunLoop()
        XCTAssertNotNil(allSubviews(in: importWindow.contentView).compactMap { $0 as? NSTableView }.first)
        assertAllPickersValid(in: importWindow.contentView, since: start)
        importWindow.orderOut(nil)

        // Live policy parity: preview changes reflect .disableGuarded -> .skipGuarded -> .allowGuarded
        XCTAssertTrue(ImportProfileSheet.hasApplicableChanges(in: store.previewImport(profile, policy: .disableGuarded)))
        let skipPreview = store.previewImport(profile, policy: .skipGuarded)
        XCTAssertEqual(skipPreview.first(where: { $0.title == "Imported Shell" })?.kind, .skipped)
        XCTAssertEqual(skipPreview.first(where: { $0.title == "Missing App" })?.advisoryNote, "Not installed on this Mac")

        // 2. Host MainView cleanly first to capture baseline table height, then apply guarded import
        let ui = UIState()
        ui.sidebar = .custom
        let (mainWindow, _) = hostFlowWindow(
            MainView()
                .environment(store)
                .environment(ui)
        )
        defer { mainWindow.orderOut(nil) }
        try store.addCustomHotkey(CustomHotkey(
            name: "Seeded Custom",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
        ))
        pumpRunLoop()
        mainWindow.layoutIfNeeded()
        let baselineHeight = tableScrollHeight(in: mainWindow.contentView)

        try await store.applyImport(profile, sourceName: "guard-flow.json")
        XCTAssertNil(store.customHotkey(id: blockedItem.id))
        XCTAssertEqual(store.customHotkey(id: guardedScript.id)?.isEnabled, false)
        XCTAssertEqual(store.customHotkey(id: missingApp.id)?.isEnabled, true)
        XCTAssertEqual(store.unreviewedImportedHotkeyIDs, [guardedScript.id])
        XCTAssertEqual(store.pendingImportedReviewIDs, [guardedScript.id])

        // 3. MainView shows ONE top banner (review > warnings) plus a "+N more" disclosure, and clears each independently
        ui.selectedEntryID = ShortcutEntry.id(forCustom: guardedScript.id)
        XCTAssertEqual(TopBannerSlot.activeKinds(in: store), [.pendingReview, .importWarnings])
        pumpRunLoop()
        mainWindow.layoutIfNeeded()
        mainWindow.displayIfNeeded()
        let topCollapsed = entriesTableView(in: mainWindow.contentView)?.enclosingScrollView?.superview?.frame.minY ?? 0
        XCTAssertGreaterThan(topCollapsed, 60, "Highest-priority banner plus disclosure must offset table top")

        store.lastImportWarnings = []
        pumpRunLoop()
        mainWindow.layoutIfNeeded()
        mainWindow.displayIfNeeded()
        let topSummaryOnly = entriesTableView(in: mainWindow.contentView)?.enclosingScrollView?.superview?.frame.minY ?? 0
        XCTAssertLessThan(topSummaryOnly, topCollapsed, "Disclosure row must disappear when a single banner remains")
        XCTAssertGreaterThan(topSummaryOnly, 60, "Summary review banner must offset table top after warnings are dismissed")

        // ProfilesSettingsTab mounts cleanly and shows Last Import review banner button
        let (profilesWindow, _) = hostFlowWindow(
            ProfilesSettingsTab(presentedSheet: .constant(nil))
                .environment(store)
                .environment(ui),
            size: NSSize(width: 580, height: 480)
        )
        defer { profilesWindow.orderOut(nil) }
        assertAllPickersValid(in: profilesWindow.contentView, since: start)
        let reviewBannerFocusRings = focusRingFrames(in: profilesWindow.contentView)
            .filter { $0.minY > 120 && $0.width < 220 }
        XCTAssertFalse(reviewBannerFocusRings.isEmpty, "ProfilesSettingsTab must render Review Disabled button when pending review items exist")

        // Marking reviewed clears unreviewedImportedHotkeyIDs and restores MainView table geometry to baseline
        store.markImportedHotkeyReviewed(guardedScript.id)
        pumpRunLoop()
        mainWindow.layoutIfNeeded()
        mainWindow.displayIfNeeded()
        let topAfterReviewed = entriesTableView(in: mainWindow.contentView)?.enclosingScrollView?.superview?.frame.minY ?? 0
        XCTAssertTrue(store.unreviewedImportedHotkeyIDs.isEmpty)
        XCTAssertTrue(store.pendingImportedReviewIDs.isEmpty)
        XCTAssertLessThan(topAfterReviewed, topSummaryOnly)
        XCTAssertEqual(tableScrollHeight(in: mainWindow.contentView), baselineHeight, accuracy: 1)

        // 4. MenuBarView lists active custom hotkeys first + shows disabled review link within 360x560 budget
        let menuHost = NSHostingView(
            rootView: MenuBarView()
                .environment(store)
                .environment(ui)
        )
        let menuSize = menuHost.fittingSize
        XCTAssertEqual(menuSize.width, 360, accuracy: 1)
        XCTAssertLessThanOrEqual(menuSize.height, 560)
    }

    func testFlow18_ScriptSheetActionDraftPreservationAndCustomDetailExpandedEditor() async throws {
        let start = Date()
        let store = makeStore()
        await store.reloadAll()

        // 1. HotkeyAction.switchKind preserves per-kind drafts across kind switches & expanded mode
        var draftAction = HotkeyAction(kind: .shellScript, value: "echo initial")
        var cache: [HotkeyAction.Kind: String] = [:]

        draftAction.switchKind(
            to: .appleScript,
            draftValuesByKind: &cache,
            installedApps: store.installedApps,
            shortcutsList: ["Morning Routine"]
        )
        XCTAssertEqual(draftAction.kind, .appleScript)
        XCTAssertEqual(draftAction.value, "")
        draftAction.value = "display notification \"ok\""

        draftAction.switchKind(
            to: .openURL,
            draftValuesByKind: &cache,
            installedApps: store.installedApps,
            shortcutsList: ["Morning Routine"]
        )
        XCTAssertEqual(draftAction.kind, .openURL)
        XCTAssertEqual(draftAction.value, "")
        draftAction.value = "https://example.com"

        draftAction.switchKind(
            to: .shellScript,
            draftValuesByKind: &cache,
            installedApps: store.installedApps,
            shortcutsList: ["Morning Routine"]
        )
        XCTAssertEqual(draftAction.value, "echo initial")

        // 2. Host NewCustomHotkeySheet in .openURL and .shellScript (normal & expanded) without Picker warnings
        let ui = UIState()
        let urlDraft = CustomHotkey(
            name: "Docs URL",
            combo: nil,
            action: HotkeyAction(kind: .openURL, value: "https://example.com")
        )
        let (urlSheetWindow, _) = hostFlowWindow(
            NewCustomHotkeySheet(initialDraft: urlDraft)
                .environment(store)
                .environment(ui),
            size: NSSize(width: 560, height: 420)
        )
        XCTAssertTrue(textFieldValues(in: urlSheetWindow.contentView).contains("https://example.com"))
        assertAllPickersValid(in: urlSheetWindow.contentView, since: start)
        urlSheetWindow.orderOut(nil)

        let scriptDraft = CustomHotkey(
            name: "Script Draft",
            combo: nil,
            action: HotkeyAction(kind: .shellScript, value: "echo expanded")
        )
        let (expandedSheetWindow, _) = hostFlowWindow(
            NewCustomHotkeySheet(initialDraft: scriptDraft, initialEditorExpanded: true)
                .environment(store)
                .environment(ui),
            size: NSSize(width: 740, height: 660)
        )
        XCTAssertTrue(textViewValues(in: expandedSheetWindow.contentView).contains("echo expanded"))
        assertAllPickersValid(in: expandedSheetWindow.contentView, since: start)
        expandedSheetWindow.orderOut(nil)
    }

    func testFlow19_ChainedFilterBarInlineSearchFocusAndDirtyDraftAcrossFacets() async throws {
        let start = Date()
        let store = makeStore()
        await store.reloadAll()

        let shellCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_G), modifiers: [.control, .option])
        let enabledShell = CustomHotkey(
            name: "Deploy Script",
            combo: shellCombo,
            action: HotkeyAction(kind: .shellScript, value: "echo deploy"),
            isEnabled: true
        )
        let disabledLaunch = CustomHotkey(
            name: "Disabled Finder",
            combo: shellCombo,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder"),
            isEnabled: false
        )
        try store.addCustomHotkey(enabledShell)
        try store.addCustomHotkey(disabledLaunch)
        try store.setSystemShortcut(
            id: 79,
            combo: KeyCombo(keyCode: UInt16(kVK_LeftArrow), modifiers: [.control, .option]),
            enabled: true
        )

        let ui = UIState()
        let (window, _) = hostFlowWindow(
            MainView()
                .environment(store)
                .environment(ui)
        )
        defer { window.orderOut(nil) }

        let baselineCount = store.allEntries.count
        XCTAssertEqual(entriesTableView(in: window.contentView)?.numberOfRows, baselineCount)

        // 1. InlineSearchField focusNonce brings first responder to NSSearchField and syncs text
        let searchField = try XCTUnwrap(
            allSubviews(in: window.contentView).compactMap { $0 as? NSSearchField }.first
        )
        ui.searchFocusNonce &+= 1
        pumpRunLoop()
        XCTAssertTrue(
            window.firstResponder === searchField || (window.firstResponder as? NSTextView)?.delegate as AnyObject? === searchField,
            "Incrementing searchFocusNonce must focus InlineSearchField"
        )

        // 2. Chained facets update MainView table rows cleanly
        ui.sourceFilter = .custom
        pumpRunLoop()
        XCTAssertEqual(entriesTableView(in: window.contentView)?.numberOfRows, 2)

        ui.categoryFilter = HotkeyAction.Kind.shellScript.label
        pumpRunLoop()
        XCTAssertEqual(entriesTableView(in: window.contentView)?.numberOfRows, 1)

        ui.enabledFilter = .disabled
        pumpRunLoop()
        XCTAssertNil(entriesTableView(in: window.contentView), "0 matching shortcuts should render ContentUnavailableView")

        // Clear restores all entries and clears NSSearchField.stringValue
        ui.searchText = "Deploy"
        pumpRunLoop()
        XCTAssertEqual(searchField.stringValue, "Deploy")
        ui.clearAllFilters()
        pumpRunLoop()
        XCTAssertEqual(searchField.stringValue, "")
        XCTAssertEqual(entriesTableView(in: window.contentView)?.numberOfRows, baselineCount)

        // 3. Dirty draft survives hiding via new facet filters when selected entry still exists
        let shellID = ShortcutEntry.id(forCustom: enabledShell.id)
        ui.selectedEntryID = shellID
        pumpRunLoop()
        ui.hasUnsavedDetailEdits = true
        ui.modifiedOnly = true
        ui.sourceFilter = .appMenu
        pumpRunLoop()
        XCTAssertEqual(ui.selectedEntryID, shellID)
        XCTAssertTrue(ui.hasUnsavedDetailEdits)

        // 4. Sidebar switch to .systemCategory resets sourceFilter & categoryFilter while keeping enabledFilter/modifiedOnly
        ui.hasUnsavedDetailEdits = false
        ui.clearAllFilters()
        ui.sourceFilter = .custom
        ui.categoryFilter = HotkeyAction.Kind.shellScript.label
        ui.enabledFilter = .enabled
        ui.modifiedOnly = true
        ui.requestSelectSidebar(.systemCategory("Mission Control"))
        pumpRunLoop()
        XCTAssertEqual(ui.sourceFilter, .all)
        XCTAssertNil(ui.categoryFilter)
        XCTAssertEqual(ui.enabledFilter, .enabled)
        XCTAssertTrue(ui.modifiedOnly)
        XCTAssertEqual(entriesTableView(in: window.contentView)?.numberOfRows, 1)

        assertAllPickersValid(in: window.contentView, since: start)
    }

    func testSidebarSwitchResetsFacetsHiddenByTargetScope() async throws {
        let ui = UIState()

        // Conflicts hides the State facet: a stale State filter must not keep filtering silently.
        ui.enabledFilter = .disabled
        ui.requestSelectSidebar(.conflicts)
        XCTAssertEqual(ui.sidebar, .conflicts)
        XCTAssertEqual(ui.enabledFilter, .all)

        // Conflicts still exposes Modified, so that facet is preserved.
        ui.modifiedOnly = true
        ui.requestSelectSidebar(.all)
        ui.requestSelectSidebar(.conflicts)
        XCTAssertTrue(ui.modifiedOnly)

        // Custom hides the Modified facet.
        ui.requestSelectSidebar(.custom)
        XCTAssertFalse(ui.modifiedOnly)
        ui.modifiedOnly = true
        ui.requestSelectSidebar(.appMenusAll)
        XCTAssertFalse(ui.modifiedOnly)
        ui.modifiedOnly = true
        ui.requestSelectSidebar(.appMenuDomain("com.apple.Safari"))
        XCTAssertFalse(ui.modifiedOnly)

        // System categories expose both State and Modified: both are preserved.
        ui.requestSelectSidebar(.all)
        ui.enabledFilter = .enabled
        ui.modifiedOnly = true
        ui.requestSelectSidebar(.systemCategory("Mission Control"))
        XCTAssertEqual(ui.enabledFilter, .enabled)
        XCTAssertTrue(ui.modifiedOnly)
    }

    func testCustomHotkeyNewDraftAndDisplayNameDefaults() {
        let draft = CustomHotkey.newDraft
        XCTAssertEqual(draft.name, "")
        XCTAssertNil(draft.combo)
        XCTAssertEqual(draft.action.kind, .launchApp)
        XCTAssertEqual(draft.action.value, "com.apple.Terminal")
        XCTAssertEqual(draft.displayName, "Untitled Hotkey")
        XCTAssertNotEqual(draft.id, CustomHotkey.newDraft.id)

        var named = draft
        named.name = "Open Terminal"
        XCTAssertEqual(named.displayName, "Open Terminal")
    }

    func testPresentNewSheetsRespectExistingSheetAndSidebarDomain() {
        let ui = UIState()
        ui.presentNewCustomHotkey()
        XCTAssertEqual(ui.presentedSheet, .newCustomHotkey)
        ui.presentNewAppMenuShortcut()
        XCTAssertEqual(ui.presentedSheet, .newCustomHotkey, "A presented sheet must not be replaced")

        ui.presentedSheet = nil
        ui.sidebar = .appMenuDomain("com.apple.Safari")
        ui.presentNewAppMenuShortcut()
        XCTAssertEqual(ui.presentedSheet, .newAppMenuShortcut(domain: "com.apple.Safari"))
    }
}
