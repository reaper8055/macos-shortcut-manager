import AppKit
import ApplicationServices
import Carbon.HIToolbox
import SwiftUI
import XCTest
@testable import ShortcutManager

/// Inspector layout, sortable table, top banner slot, menu bar, a11y and detail polish.
@MainActor
final class InspectorTableAndMenuBarTests: XCTestCase, UILayoutTestHarness {
    @MainActor
    @Observable
    fileprivate final class ResignHarness {
        var resign = false
    }

    private struct ResignHarnessView: View {
        var model: ResignHarness
        var body: some View {
            InlineSearchField(text: .constant(""), focusNonce: 0, resignFocus: model.resign)
        }
    }

    private var tempDir: TemporaryDirectory!

    override func setUp() async throws {
        tempDir = try TemporaryDirectory(prefix: "InspectorTableAndMenuBar")
    }

    override func tearDown() async throws {
        tempDir?.cleanup()
        tempDir = nil
    }

    private func makeStore() async -> ShortcutStore {
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()
        return store
    }

    // MARK: - Sorting

    func testComboSortPutsMissingCombosLastInBothDirectionsAndUsesNaturalKeyOrder() {
        let f10 = ShortcutEntry(
            source: .custom(UUID()), title: "F10", category: "Custom Hotkeys",
            combo: KeyCombo(keyCode: UInt16(kVK_F10), modifiers: []), isEnabled: true
        )
        let f2 = ShortcutEntry(
            source: .custom(UUID()), title: "F2", category: "Custom Hotkeys",
            combo: KeyCombo(keyCode: UInt16(kVK_F2), modifiers: []), isEnabled: true
        )
        let cmdShiftA = ShortcutEntry(
            source: .custom(UUID()), title: "ShiftCmdA", category: "Custom Hotkeys",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.shift, .command]), isEnabled: true
        )
        let cmdA = ShortcutEntry(
            source: .custom(UUID()), title: "CmdA", category: "Custom Hotkeys",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.command]), isEnabled: true
        )
        let none = ShortcutEntry(
            source: .custom(UUID()), title: "None", category: "Custom Hotkeys", combo: nil, isEnabled: true
        )
        let input = [none, f10, cmdShiftA, f2, cmdA]

        let forward = ShortcutTableSorting.sorted(
            input,
            using: [ShortcutSortComparator(.shortcut, order: .forward)],
            categoryName: { $0.category }
        )
        XCTAssertEqual(forward.map(\.title), ["CmdA", "ShiftCmdA", "F2", "F10", "None"])

        let reverse = ShortcutTableSorting.sorted(
            input,
            using: [ShortcutSortComparator(.shortcut, order: .reverse)],
            categoryName: { $0.category }
        )
        XCTAssertEqual(reverse.map(\.title), ["F10", "F2", "ShiftCmdA", "CmdA", "None"])
    }

    func testEmptySortOrderKeepsNaturalOrderAndAllColumnsSortCleanly() {
        let entries = [
            ShortcutEntry(source: .system(id: 1), title: "Charlie", category: "Windows", combo: nil, isEnabled: false),
            ShortcutEntry(source: .custom(UUID()), title: "alpha", category: "Actions", combo: nil, isEnabled: true),
            ShortcutEntry(source: .appMenu(domain: "com.apple.Safari", menuTitle: "Zoom"), title: "Bravo", category: "Safari", combo: nil, isEnabled: true)
        ]
        XCTAssertEqual(
            ShortcutTableSorting.sorted(entries, using: [], categoryName: { $0.category }).map(\.title),
            ["Charlie", "alpha", "Bravo"]
        )
        XCTAssertEqual(
            ShortcutTableSorting.sorted(entries, using: [ShortcutSortComparator(.name)], categoryName: { $0.category }).map(\.title),
            ["alpha", "Bravo", "Charlie"]
        )
        XCTAssertEqual(
            ShortcutTableSorting.sorted(
                entries, using: [ShortcutSortComparator(.name, order: .reverse)], categoryName: { $0.category }
            ).map(\.title),
            ["Charlie", "Bravo", "alpha"]
        )
        XCTAssertEqual(
            ShortcutTableSorting.sorted(entries, using: [ShortcutSortComparator(.source)], categoryName: { $0.category }).map(\.source.kindName),
            ["App Menu", "Custom", "System"]
        )
        XCTAssertEqual(
            ShortcutTableSorting.sorted(entries, using: [ShortcutSortComparator(.category)], categoryName: { $0.category }).map(\.category),
            ["Actions", "Safari", "Windows"]
        )
        XCTAssertEqual(
            ShortcutTableSorting.sorted(entries, using: [ShortcutSortComparator(.enabled)], categoryName: { $0.category }).map(\.isEnabled),
            [true, true, false]
        )
    }

    // MARK: - TopBannerSlot

    func testTopBannerSlotPriorityOrder() async throws {
        let store = await makeStore()
        XCTAssertEqual(TopBannerSlot.activeKinds(in: store), [])

        store.needsLogout = true
        XCTAssertEqual(TopBannerSlot.activeKinds(in: store), [.needsLogout])
        store.lastImportWarnings = ["w"]
        XCTAssertEqual(TopBannerSlot.activeKinds(in: store), [.importWarnings, .needsLogout])

        let guarded = CustomHotkey(
            name: "Guarded",
            combo: nil,
            action: HotkeyAction(kind: .shellScript, value: "echo hi"),
            isEnabled: false
        )
        try store.addCustomHotkey(guarded)
        store.recordImportedGuardedHotkeys([guarded.id])
        store.lastImportSummary = ImportSummary(
            sourceName: "p.json",
            appliedCount: 1,
            disabledByGuardIDs: [guarded.id],
            skippedMessages: ["w"]
        )
        XCTAssertEqual(TopBannerSlot.activeKinds(in: store), [.pendingReview, .importWarnings, .needsLogout])

        store.backgroundError = PresentableError(title: "E", message: "boom")
        XCTAssertEqual(
            TopBannerSlot.activeKinds(in: store),
            [.backgroundError, .pendingReview, .importWarnings, .needsLogout]
        )
    }

    func testTopBannerSlotExpandedIsTallerThanCollapsedAndExposesDisclosureLabel() async throws {
        let store = await makeStore()
        store.backgroundError = PresentableError(title: "E", message: "boom")
        store.needsLogout = true
        store.lastImportWarnings = ["w"]

        func height(expanded: Bool) -> CGFloat {
            let host = NSHostingView(
                rootView: TopBannerSlot(initiallyExpanded: expanded)
                    .environment(store)
                    .environment(UIState())
                    .frame(width: 600)
            )
            return host.fittingSize.height
        }
        let collapsed = height(expanded: false)
        let expanded = height(expanded: true)
        XCTAssertGreaterThan(collapsed, 20)
        XCTAssertGreaterThan(expanded, collapsed + 40, "Expanded slot shows every active banner")

        let (expandedWindow, _) = hostInWindow(
            TopBannerSlot(initiallyExpanded: true)
                .environment(store)
                .environment(UIState()),
            size: NSSize(width: 600, height: 220),
            sizingOptions: []
        )
        defer { expandedWindow.orderOut(nil) }
        XCTAssertNotNil(axElementFrame(identifier: "banner.moreToggle", in: expandedWindow))
        XCTAssertTrue(accessibilityTextValues(in: expandedWindow).contains(where: { $0.text == "Show less" }))

        store.needsLogout = false
        store.lastImportWarnings = []
        let single = height(expanded: false)
        XCTAssertLessThan(single, collapsed, "A lone banner has no disclosure row")
    }

    // MARK: - Inspector state & layout

    func testHidingInspectorWithUnsavedEditsRequiresConfirmation() {
        let ui = UIState()
        XCTAssertTrue(ui.isInspectorPresented)

        ui.requestSetInspectorPresented(false)
        XCTAssertFalse(ui.isInspectorPresented)
        ui.requestSetInspectorPresented(true)

        ui.hasUnsavedDetailEdits = true
        ui.requestSetInspectorPresented(false)
        XCTAssertTrue(ui.isInspectorPresented, "Dirty draft must block hiding")
        XCTAssertEqual(ui.pendingNavigation, .hideInspector)
        ui.cancelPendingNavigation()
        XCTAssertTrue(ui.isInspectorPresented)

        ui.requestSetInspectorPresented(false)
        ui.confirmDiscardPendingNavigation()
        XCTAssertFalse(ui.isInspectorPresented)
        XCTAssertFalse(ui.hasUnsavedDetailEdits)
    }

    private func assertNoOverflowAndWideSearch(
        ui: UIState,
        size: NSSize,
        expectedMinWindowWidth: CGFloat,
        store: ShortcutStore,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let (window, _) = hostInWindow(
            MainView().environment(store).environment(ui),
            size: size
        )
        defer { window.orderOut(nil) }
        XCTAssertGreaterThanOrEqual(window.minSize.width, expectedMinWindowWidth - 1, file: file, line: line)

        let contentRoot = try XCTUnwrap(window.contentView, file: file, line: line)
        let overflow = allSubviews(in: contentRoot.superview).filter {
            String(describing: type(of: $0)).contains("ClippedItemsIndicator") && isEffectivelyVisible($0)
        }
        XCTAssertTrue(overflow.isEmpty, "Toolbar must not overflow (>>) at \(size)", file: file, line: line)

        let search = try XCTUnwrap(
            allSubviews(in: contentRoot).compactMap { $0 as? NSSearchField }.first(where: { isEffectivelyVisible($0) }),
            file: file, line: line
        )
        let frame = search.convert(search.bounds, to: contentRoot)
        XCTAssertGreaterThanOrEqual(frame.width, 180, "Search field \(frame.width)pt at \(size)", file: file, line: line)
    }

    func testToolbarAndSearchFieldFitWithInspectorOnAndOff() async throws {
        let store = await makeStore()

        let on = UIState()
        on.isInspectorPresented = true
        try assertNoOverflowAndWideSearch(
            ui: on,
            size: NSSize(width: 1080, height: 560),
            expectedMinWindowWidth: 1060,
            store: store
        )

        let off = UIState()
        off.isInspectorPresented = false
        try assertNoOverflowAndWideSearch(
            ui: off,
            size: NSSize(width: 740, height: 560),
            expectedMinWindowWidth: 740,
            store: store
        )
    }

    func testSourceColumnOnlyInAllShortcuts() async throws {
        let store = await makeStore()
        try store.addCustomHotkey(CustomHotkey(
            name: "Custom Sample",
            combo: nil,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
        ))
        let ui = UIState()
        let (window, _) = hostInWindow(
            MainView().environment(store).environment(ui),
            size: NSSize(width: 1220, height: 740)
        )
        defer { window.orderOut(nil) }

        let allTable = try XCTUnwrap(entriesTableView(in: window.contentView))
        XCTAssertEqual(allTable.tableColumns.map(\.title), ["Shortcut", "Name", "Source", "Category", "On"])

        for scope in [SidebarItem.systemAll, .appMenusAll, .custom] {
            ui.requestSelectSidebar(scope)
            pumpRunLoop(seconds: 0.3)
            let scopedTable = try XCTUnwrap(entriesTableView(in: window.contentView))
            XCTAssertEqual(scopedTable.tableColumns.map(\.title), ["Shortcut", "Name", "Category", "On"])
        }
    }

    // MARK: - Menu bar

    func testMenuBarOverflowRowAndOpenVsRunLabelsKeepViewWithinBudget() async throws {
        let store = await makeStore()
        for index in 0..<14 {
            try store.addCustomHotkey(CustomHotkey(
                name: "Zeta Hotkey \(index)",
                combo: nil,
                action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
            ))
        }
        let ui = UIState()
        let host = NSHostingView(
            rootView: MenuBarView(initialQuery: "Zeta")
                .environment(store)
                .environment(ui)
        )
        let size = host.fittingSize
        XCTAssertEqual(size.width, 360, accuracy: 1)
        XCTAssertLessThanOrEqual(size.height, 560)

        let (window, _) = hostInWindow(
            MenuBarView(initialQuery: "Zeta")
                .environment(store)
                .environment(ui),
            size: size,
            sizingOptions: []
        )
        defer { window.orderOut(nil) }
        let texts = accessibilityTextValues(in: window).map(\.text)
        XCTAssertTrue(texts.contains(where: { $0.contains("Show all 14 in Shortcut Manager…") }))
        XCTAssertTrue(texts.contains(where: { $0.contains("Open") }), "Search rows must show trailing Open cue")
        XCTAssertTrue(texts.contains(where: { $0.contains("Run") }), "Custom-hotkey rows must show trailing Run cue")
    }

    func testMenuBarAutoFocusesSearchAndNavigatesResultsWithArrowsAndReturn() async throws {
        let store = await makeStore()
        for title in ["Alpha Item", "Alpha Second", "Alpha Third"] {
            try store.addCustomHotkey(CustomHotkey(
                name: title,
                combo: nil,
                action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
            ))
        }
        let ui = UIState()
        var dismissedCount = 0
        let coordinator = AppCoordinator(store: store, ui: ui)
        coordinator.registerSceneActions(openMainWindow: {}, openSettings: {})

        let (window, _) = hostInWindow(
            MenuBarView(onDismiss: { dismissedCount += 1 }, initialQuery: "Alpha")
                .environment(store)
                .environment(ui)
                .environment(coordinator),
            size: NSSize(width: 360, height: 420),
            sizingOptions: []
        )
        defer { window.orderOut(nil) }

        let searchField = try XCTUnwrap(
            allSubviews(in: window.contentView)
                .compactMap { $0 as? NSTextField }
                .first(where: { $0.isEditable }),
            "Expected editable search text field in MenuBarView"
        )
        XCTAssertNotNil(searchField.currentEditor(), "MenuBarView must auto-focus its search field on open")

        let editor = try XCTUnwrap(searchField.currentEditor() as? NSTextView)
        let delegate = try XCTUnwrap(searchField.delegate)
        // ↓ -> index 1, ↓ -> index 2, ↑ -> index 1 ("Alpha Second"), Return -> opens index 1
        XCTAssertTrue(delegate.control?(searchField, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))) == true)
        XCTAssertTrue(delegate.control?(searchField, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))) == true)
        XCTAssertTrue(delegate.control?(searchField, textView: editor, doCommandBy: #selector(NSResponder.moveUp(_:))) == true)
        pumpRunLoop(seconds: 0.05)
        XCTAssertTrue(delegate.control?(searchField, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))) == true)
        pumpRunLoop(seconds: 0.05)

        let secondID = try XCTUnwrap(store.customHotkeys.first(where: { $0.name == "Alpha Second" })?.id)
        XCTAssertEqual(ui.selectedEntryID, ShortcutEntry.id(forCustom: secondID))
        XCTAssertEqual(dismissedCount, 1)
    }

    // MARK: - A11y / Popover / Detail polish

    func testPopoverAXGroupsContainReachableChipsAndOpeningPopoverResignsSearchFocus() async throws {
        let store = await makeStore()
        let ui = UIState()
        let session = RecorderSession()

        // 1. Opening filter popover (resignFocus = true) resigns InlineSearchField first responder
        let resignModel = ResignHarness()
        let (openBarWindow, _) = hostInWindow(
            ResignHarnessView(model: resignModel),
            size: NSSize(width: 320, height: 40),
            sizingOptions: []
        )
        defer { openBarWindow.orderOut(nil) }
        let inlineField = try XCTUnwrap(
            allSubviews(in: openBarWindow.contentView).compactMap { $0 as? NSSearchField }.first
        )
        openBarWindow.makeFirstResponder(inlineField)
        pumpRunLoop(seconds: 0.05)
        XCTAssertNotNil(inlineField.currentEditor())
        resignModel.resign = true
        pumpRunLoop(seconds: 0.1)
        XCTAssertNil(inlineField.currentEditor(), "Opening filter popover must resign InlineSearchField first responder")

        // 2. Verify directly on the live OmniboxFilterPopover AX hierarchy:
        let (popWindow, _) = hostInWindow(
            OmniboxFilterPopover(
                isPresented: .constant(true),
                count: 10,
                totalCount: 10,
                isConflicts: false,
                recorderSession: session
            )
            .environment(store)
            .environment(ui),
            size: NSSize(width: 320, height: 460),
            sizingOptions: []
        )
        defer { popWindow.orderOut(nil) }

        let axWin = try XCTUnwrap(accessibilityWindow(for: popWindow))
        func collectGroups(_ element: AXUIElement) -> [(label: String, childIDs: Set<String>)] {
            var out: [(String, Set<String>)] = []
            var roleRef: CFTypeRef?
            let role = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success
                ? (roleRef as? String)
                : nil
            if role == (kAXGroupRole as String) {
                var descRef: CFTypeRef?
                var titleRef: CFTypeRef?
                let label = (AXUIElementCopyAttributeValue(element, kAXDescriptionAttribute as CFString, &descRef) == .success ? descRef as? String : nil)
                    ?? (AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleRef) == .success ? titleRef as? String : nil)
                if let label, !label.isEmpty {
                    out.append((label, descendantIdentifiers(of: element)))
                }
            }
            var childrenRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
               let children = childrenRef as? [AXUIElement] {
                for child in children {
                    out.append(contentsOf: collectGroups(child))
                }
            }
            return out
        }

        func descendantIdentifiers(of element: AXUIElement) -> Set<String> {
            var ids: Set<String> = []
            var idRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXIdentifierAttribute as CFString, &idRef) == .success,
               let id = idRef as? String, !id.isEmpty {
                ids.insert(id)
            }
            var childrenRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
               let children = childrenRef as? [AXUIElement] {
                for child in children {
                    ids.formUnion(descendantIdentifiers(of: child))
                }
            }
            return ids
        }

        let groups = collectGroups(axWin)
        let stateGroup = try XCTUnwrap(groups.first(where: { $0.label == "State" }), "Expected AXGroup 'State'")
        XCTAssertTrue(
            Set(["filter.state.all", "filter.state.enabled", "filter.state.disabled"]).isSubset(of: stateGroup.childIDs)
        )
        let sourceGroup = try XCTUnwrap(groups.first(where: { $0.label == "Source" }), "Expected AXGroup 'Source'")
        XCTAssertTrue(
            Set(["filter.source.all", "filter.source.system", "filter.source.appMenu", "filter.source.custom"])
                .isSubset(of: sourceGroup.childIDs)
        )
    }

    func testRecordingSwapsInlineSearchPlaceholderWithZeroShift() async throws {
        let store = await makeStore()
        let ui = UIState()
        let session = RecorderSession()

        let (window, _) = hostInWindow(
            OmniboxFilterBar(count: 10, totalCount: 10, isConflicts: false, recorderSession: session)
                .environment(store)
                .environment(ui),
            size: NSSize(width: 620, height: 60),
            sizingOptions: []
        )
        defer { window.orderOut(nil) }

        let root = try XCTUnwrap(window.contentView)
        let searchField = try XCTUnwrap(allSubviews(in: root).compactMap { $0 as? NSSearchField }.first)
        XCTAssertEqual(
            searchField.placeholderAttributedString?.string,
            "Search name, category, or key symbol… (⌘F)"
        )
        let keyBefore = try omniboxKeyFilterFrame(in: root)
        let filterBefore = try omniboxFilterMenuFrame(in: root)

        session.start(store: store, interpreter: KeyEventInterpreter(requireModifier: false)) { _ in }
        pumpRunLoop(seconds: 0.15)
        XCTAssertEqual(
            searchField.placeholderAttributedString?.string,
            "Press shortcut… (Esc cancel, ⌫ clear)"
        )
        let keyDuring = try omniboxKeyFilterFrame(in: root)
        let filterDuring = try omniboxFilterMenuFrame(in: root)
        XCTAssertEqual(keyDuring.minX, keyBefore.minX, accuracy: 0.5)
        XCTAssertEqual(filterDuring.minX, filterBefore.minX, accuracy: 0.5)

        session.stop(store: store)
        pumpRunLoop(seconds: 0.15)
        XCTAssertEqual(
            searchField.placeholderAttributedString?.string,
            "Search name, category, or key symbol… (⌘F)"
        )
    }

    func testDetailHeadersSymbolicIDRowAndTestDraftLabel() async throws {
        let store = await makeStore()
        let ui = UIState()

        // 1. SystemShortcutDetailView shows secondary "Symbolic Hotkey ID" row instead of "ID #64" capsule
        let sysEntry = ShortcutEntry(
            source: .system(id: 64),
            title: "Show Spotlight search",
            category: "Spotlight",
            combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.command]),
            isEnabled: true,
            isCustomized: false,
            defaultCombo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.command]),
            isReadOnly: false
        )
        let (sysWindow, _) = hostInWindow(
            SystemShortcutDetailView(entry: sysEntry).environment(store),
            size: NSSize(width: 380, height: 420),
            sizingOptions: []
        )
        defer { sysWindow.orderOut(nil) }
        let sysTexts = Set(accessibilityTextValues(in: sysWindow).map(\.text))
        XCTAssertTrue(sysTexts.contains("Symbolic Hotkey ID"))
        XCTAssertTrue(sysTexts.contains("64"))
        XCTAssertFalse(sysTexts.contains("ID #64"))

        // 2. CustomHotkeyDetailView unified header "Custom Hotkey" + "Test Action" vs "Test Draft"
        let hk = CustomHotkey(
            name: "Open Docs",
            combo: nil,
            action: HotkeyAction(kind: .openURL, value: "https://example.com")
        )
        try store.addCustomHotkey(hk)
        let (detailWindow, _) = hostInWindow(
            CustomHotkeyDetailView(hotkey: hk)
                .environment(store)
                .environment(ui),
            size: NSSize(width: 400, height: 520),
            sizingOptions: []
        )
        defer { detailWindow.orderOut(nil) }
        let initialTexts = Set(accessibilityTextValues(in: detailWindow).map(\.text))
        XCTAssertTrue(initialTexts.contains("Custom Hotkey"))
        XCTAssertFalse(initialTexts.contains("Custom Global Hotkey"))
        XCTAssertTrue(initialTexts.contains("Test Action"))
        XCTAssertFalse(initialTexts.contains("Test Draft"))

        // Editing ONLY the Name keeps "Test Action" (draft.action == lastSynced.action)
        let editableFields = allSubviews(in: detailWindow.contentView)
            .compactMap { $0 as? NSTextField }
            .filter { $0.isEditable }
        let nameField = try XCTUnwrap(editableFields.first(where: { $0.stringValue == "Open Docs" }))
        nameField.stringValue = "Renamed Docs"
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: nameField)
        pumpRunLoop(seconds: 0.1)
        let afterNameEditTexts = Set(accessibilityTextValues(in: detailWindow).map(\.text))
        XCTAssertTrue(afterNameEditTexts.contains("Test Action"))
        XCTAssertFalse(afterNameEditTexts.contains("Test Draft"))

        // Editing the URL action switches the button to "Test Draft" (draft.action != lastSynced.action)
        let urlField = try XCTUnwrap(editableFields.first(where: { $0.stringValue == "https://example.com" }))
        urlField.stringValue = "https://example.org"
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: urlField)
        pumpRunLoop(seconds: 0.1)
        let afterActionEditTexts = Set(accessibilityTextValues(in: detailWindow).map(\.text))
        XCTAssertTrue(afterActionEditTexts.contains("Test Draft"))
        XCTAssertFalse(afterActionEditTexts.contains("Test Action"))

        // 3. NewCustomHotkeySheet unified title "New Custom Hotkey"
        let (sheetWindow, _) = hostInWindow(
            NewCustomHotkeySheet()
                .environment(store)
                .environment(ui),
            size: NSSize(width: 520, height: 420),
            sizingOptions: []
        )
        defer { sheetWindow.orderOut(nil) }
        let sheetTexts = Set(accessibilityTextValues(in: sheetWindow).map(\.text))
        XCTAssertTrue(sheetTexts.contains("New Custom Hotkey"))
        XCTAssertFalse(sheetTexts.contains("New Custom Global Hotkey"))
    }
}
