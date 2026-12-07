import AppKit
import Carbon.HIToolbox
import SwiftUI
import XCTest
@testable import ShortcutManager

/// Omnibox filter bar and filter popover layout geometry.
@MainActor
final class OmniboxPopoverLayoutTests: XCTestCase, UILayoutTestHarness {
    func testMainViewChainedFilterBarAtMinSizeHasNoClippingAndUnambiguousRecorder() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutOmniboxFilterBar")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: InMemoryPreferencesBackend.seededBaseline(),
            candidateDomains: { ["com.apple.Safari"] }
        )
        await store.reloadAll()

        let longCategoryCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_R), modifiers: [.control, .option])
        try store.addCustomHotkey(CustomHotkey(
            name: "Morning Shortcut",
            combo: longCategoryCombo,
            action: HotkeyAction(kind: .runShortcut, value: "Morning Routine")
        ))
        try store.addCustomHotkey(CustomHotkey(
            name: "Shell Action",
            combo: nil,
            action: HotkeyAction(kind: .shellScript, value: "echo hi")
        ))

        let ui = UIState()
        let filterSession = RecorderSession()
        store.customHotkeysPaused = true
        let (window, _) = hostInWindow(
            MainView(filterRecorderSession: filterSession)
                .environment(store)
                .environment(ui),
            size: NSSize(width: 1080, height: 560)
        )
        defer { window.orderOut(nil) }

        let contentRoot = try XCTUnwrap(window.contentView)
        let titlebarAndContentViews = allSubviews(in: contentRoot.superview)
        let visibleClippedIndicators = titlebarAndContentViews.filter {
            String(describing: type(of: $0)).contains("ClippedItemsIndicator") && isEffectivelyVisible($0)
        }
        XCTAssertTrue(
            visibleClippedIndicators.isEmpty,
            "MainView toolbar must not overflow with >> at 1080x560"
        )

        let splitViews = allSubviews(in: contentRoot).compactMap { $0 as? NSSplitView }
        XCTAssertFalse(splitViews.isEmpty)
        let entriesTable = try XCTUnwrap(entriesTableView(in: contentRoot))
        let contentPaneView = try XCTUnwrap(
            splitViews
                .flatMap(\.arrangedSubviews)
                .filter { entriesTable.isDescendant(of: $0) }
                .min(by: { $0.bounds.width < $1.bounds.width }),
            "Expected NSSplitView arrangedSubview hosting the content column"
        )
        let contentPaneFrame = contentPaneView.convert(contentPaneView.bounds, to: contentRoot)
        XCTAssertGreaterThanOrEqual(contentPaneFrame.width, 515)

        // 1. Idle Omnibox: borderless NSSearchField >= 180pt, AXSearchField preserved, single-row alignment, stationary Key button
        let idleSearchField = try XCTUnwrap(
            allSubviews(in: contentRoot)
                .compactMap { $0 as? NSSearchField }
                .first(where: { isEffectivelyVisible($0) }),
            "Expected visible NSSearchField in OmniboxFilterBar"
        )
        XCTAssertEqual((idleSearchField.cell as? NSSearchFieldCell)?.accessibilitySubrole(), .searchField)
        let idleSearchFrame = idleSearchField.convert(idleSearchField.bounds, to: contentRoot)
        XCTAssertGreaterThanOrEqual(idleSearchFrame.width, 180, "Idle Omnibox search field width must be >= 180pt, got \(idleSearchFrame.width)")

        let keyBefore = try omniboxKeyFilterFrame(in: contentRoot)
        let filterBefore = try omniboxFilterMenuFrame(in: contentRoot)
        XCTAssertEqual(keyBefore.width, 72, accuracy: 1.0)
        XCTAssertEqual(filterBefore.width, 74, accuracy: 1.0)
        XCTAssertLessThanOrEqual(filterBefore.maxX, contentPaneFrame.maxX)

        // Placeholder drawingRect and focused field-editor cursor align vertically with Omnibox buttons
        let cellDrawingRect = try XCTUnwrap(idleSearchField.cell?.drawingRect(forBounds: idleSearchField.bounds))
        let drawingRectInRoot = idleSearchField.convert(cellDrawingRect, to: contentRoot)
        XCTAssertEqual(
            drawingRectInRoot.midY,
            keyBefore.midY,
            accuracy: 1.5,
            "Omnibox search placeholder/text drawingRect midY (\(drawingRectInRoot.midY)) must match button midY (\(keyBefore.midY))"
        )
        window.makeFirstResponder(idleSearchField)
        pumpRunLoop(seconds: 0.1)
        let editor = try XCTUnwrap(idleSearchField.currentEditor())
        let editorFrameInRoot = editor.convert(editor.bounds, to: contentRoot)
        XCTAssertEqual(
            editorFrameInRoot.midY,
            keyBefore.midY,
            accuracy: 1.5,
            "Omnibox active field-editor cursor midY (\(editorFrameInRoot.midY)) must match button midY (\(keyBefore.midY))"
        )
        window.makeFirstResponder(nil)
        pumpRunLoop(seconds: 0.1)

        filterSession.start(store: store, interpreter: KeyEventInterpreter(requireModifier: false)) { _ in }
        pumpRunLoop()
        let keyDuring = try omniboxKeyFilterFrame(in: contentRoot)
        let filterDuring = try omniboxFilterMenuFrame(in: contentRoot)
        XCTAssertEqual(keyDuring.minX, keyBefore.minX, accuracy: 0.5)
        XCTAssertEqual(keyDuring.minY, keyBefore.minY, accuracy: 0.5)
        XCTAssertEqual(keyDuring.width, keyBefore.width, accuracy: 0.5)
        XCTAssertEqual(filterDuring.minX, filterBefore.minX, accuracy: 0.5)
        XCTAssertEqual(filterDuring.width, filterBefore.width, accuracy: 0.5)
        filterSession.stop(store: store)
        pumpRunLoop()

        // 2. Active multi-filter state keeps search bar full-width (>= 180pt) without duplicate chips and with 0.0pt right-cluster shift
        ui.sourceFilter = .appMenu
        ui.categoryFilter = HotkeyAction.Kind.runShortcut.label
        ui.enabledFilter = .disabled
        ui.modifiedOnly = true
        ui.comboFilter = longCategoryCombo
        ui.searchText = "Shortcut"
        window.layoutIfNeeded()
        window.displayIfNeeded()
        pumpRunLoop()
        window.layoutIfNeeded()
        window.displayIfNeeded()

        let activeSearchField = try XCTUnwrap(
            allSubviews(in: contentRoot)
                .compactMap { $0 as? NSSearchField }
                .first(where: { isEffectivelyVisible($0) })
        )
        let activeSearchFrame = activeSearchField.convert(activeSearchField.bounds, to: contentRoot)
        XCTAssertGreaterThanOrEqual(
            activeSearchFrame.width,
            180,
            "Omnibox search field must remain full-width (>= 180pt) without duplicate inline filter tokens, got \(activeSearchFrame.width)"
        )

        let keyAfter = try omniboxKeyFilterFrame(in: contentRoot)
        let filterAfter = try omniboxFilterMenuFrame(in: contentRoot)
        XCTAssertEqual(keyAfter.minX, keyBefore.minX, accuracy: 0.5, "Key button must shift 0.0pt across facets & Clear")
        XCTAssertEqual(keyAfter.width, keyBefore.width, accuracy: 0.5)
        XCTAssertEqual(filterAfter.minX, filterBefore.minX, accuracy: 0.5, "Filter button must shift 0.0pt across facets & Clear")
        XCTAssertEqual(filterAfter.width, filterBefore.width, accuracy: 0.5)
        XCTAssertEqual(filterAfter.maxX, filterBefore.maxX, accuracy: 0.5)

        let axItems = accessibilityTextValues(in: window).compactMap { item -> (text: String, frame: NSRect)? in
            let frame = contentRoot.convert(window.convertFromScreen(item.frame), from: nil)
            guard frame.width > 10 && frame.height > 10 else { return nil }
            return (item.text, frame)
        }
        XCTAssertFalse(
            axItems.contains(where: { $0.text.contains("Remove filter") }),
            "Omnibox must not duplicate inline removable filter tokens inside the search bar"
        )
        let keyAX = try XCTUnwrap(
            axItems.first(where: { $0.text == "Filter by key" }),
            "Expected Filter by key in AX tree"
        )
        let filterMenuAX = try XCTUnwrap(
            axItems.first(where: { $0.text == "Filters, 4 active" }),
            "Expected Filters, 4 active in AX tree; saw \(axItems.map(\.text))"
        )
        let clearAX = try XCTUnwrap(
            axItems.first(where: { $0.text == "Clear" }),
            "Expected Clear button in AX tree"
        )
        XCTAssertLessThan(clearAX.frame.width, 68, "Clear micro-pill must stay strictly < 68pt wide")
        XCTAssertLessThanOrEqual(clearAX.frame.maxX, keyAfter.minX, "Clear micro-pill must sit left of stationary Key & Filter controls")
        XCTAssertTrue(
            axItems.contains(where: { $0.text == "0 shortcuts" }),
            "Filtered Omnibox count AXStaticText must preserve MainView.filterCountLabel accessibility label"
        )

        let omniboxAXFrames = [keyAX.frame, filterMenuAX.frame, clearAX.frame]
        let omniboxButtons = buttonBoundsFrames(in: contentRoot).filter { frame in
            frame.minX >= contentPaneFrame.minX - 1
                && frame.maxX <= contentPaneFrame.maxX + 20
                && frame.minY >= activeSearchFrame.minY - 12
                && frame.maxY <= activeSearchFrame.maxY + 40
        }
        for frame in omniboxAXFrames + omniboxButtons {
            XCTAssertGreaterThanOrEqual(frame.minX, contentPaneFrame.minX - 2)
            XCTAssertLessThanOrEqual(frame.maxX, contentPaneFrame.maxX + 2, "Omnibox control overflowed content pane: \(frame) > \(contentPaneFrame.maxX)")
            XCTAssertEqual(frame.midY, activeSearchFrame.midY, accuracy: 8.0, "All Omnibox controls must stay vertically aligned on ONE single row")
        }

        // 3. PausedHotkeysStatusBar sits cleanly at the bottom of the content column (never in the titlebar)
        let resumeStatusAX = try XCTUnwrap(
            axItems.first(where: { $0.text == "Resume custom global hotkeys" }),
            "Expected Resume custom global hotkeys in bottom status bar AX tree"
        )
        XCTAssertGreaterThanOrEqual(resumeStatusAX.frame.minX, contentPaneFrame.minX - 2)
        XCTAssertLessThanOrEqual(resumeStatusAX.frame.maxX, contentPaneFrame.maxX + 2)
        XCTAssertGreaterThanOrEqual(
            resumeStatusAX.frame.minY,
            contentPaneFrame.maxY - 34,
            "PausedHotkeysStatusBar Resume action must anchor inside the 26pt bottom status bar"
        )
        XCTAssertLessThanOrEqual(resumeStatusAX.frame.maxY, contentPaneFrame.maxY + 2)
    }

    @MainActor
    @Observable
    fileprivate final class OmniboxPopoverHarnessModel {
        var count: Int = 56
        var totalCount: Int = 56
        var isPopoverPresented: Bool = false
    }

    private struct OmniboxPopoverHarnessView: View {
        @Bindable var model: OmniboxPopoverHarnessModel
        let store: ShortcutStore
        let ui: UIState
        let session: RecorderSession

        var body: some View {
            VStack(spacing: 0) {
                OmniboxFilterBar(
                    count: model.count,
                    totalCount: model.totalCount,
                    isConflicts: false,
                    recorderSession: session
                )
                .environment(store)
                .environment(ui)

                Button("Popover Anchor") {}
                    .popover(isPresented: $model.isPopoverPresented, arrowEdge: .bottom) {
                        OmniboxFilterPopover(
                            isPresented: $model.isPopoverPresented,
                            count: model.count,
                            totalCount: model.totalCount,
                            isConflicts: false,
                            recorderSession: session
                        )
                        .environment(store)
                        .environment(ui)
                    }

                Spacer(minLength: 0)
            }
            .frame(width: 518, height: 520)
        }
    }

    func testOmniboxZeroShiftAndPopoverScrollViewStability() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutOmniboxPopover")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: InMemoryPreferencesBackend.seededBaseline()
        )
        await store.reloadAll()

        // 1. Omnibox Clear lifecycle: hidden while popover is open, shown once popover dismisses (e.g. via ⌘F searchFocusNonce)
        let lifecycleUI = UIState()
        lifecycleUI.sourceFilter = .system
        lifecycleUI.modifiedOnly = true
        let lifecycleSession = RecorderSession()
        let (openPopWindow, _) = hostInWindow(
            VStack(spacing: 0) {
                OmniboxFilterBar(
                    count: 2,
                    totalCount: 31,
                    isConflicts: false,
                    recorderSession: lifecycleSession,
                    initialPopoverPresented: true
                )
                .environment(store)
                .environment(lifecycleUI)
                Spacer(minLength: 0)
            }
            .frame(width: 518, height: 300),
            size: NSSize(width: 518, height: 300),
            sizingOptions: []
        )
        defer { openPopWindow.orderOut(nil) }
        pumpRunLoop(seconds: 0.3)

        let openBarRoot = try XCTUnwrap(openPopWindow.contentView)
        let keyWhileOpen = try omniboxKeyFilterFrame(in: openBarRoot)
        let filterWhileOpen = try omniboxFilterMenuFrame(in: openBarRoot)
        let openAXTexts = accessibilityTextValues(in: openPopWindow).map(\.text)
        XCTAssertFalse(
            openAXTexts.contains("Clear"),
            "Clear micro-pill must stay hidden whenever isFilterPopoverPresented == true"
        )

        // Pressing ⌘F increments searchFocusNonce -> dismisses popover -> Clear appears with 0.0pt shift on Key & Filter
        lifecycleUI.searchFocusNonce &+= 1
        pumpRunLoop(seconds: 0.3)
        openPopWindow.layoutIfNeeded()

        let closedAXTexts = accessibilityTextValues(in: openPopWindow).map(\.text)
        XCTAssertTrue(
            closedAXTexts.contains("Clear"),
            "Clear micro-pill must appear once Filter popover closes while filters remain active"
        )
        let keyAfterClose = try omniboxKeyFilterFrame(in: openBarRoot)
        let filterAfterClose = try omniboxFilterMenuFrame(in: openBarRoot)
        XCTAssertEqual(keyAfterClose.minX, keyWhileOpen.minX, accuracy: 0.5)
        XCTAssertEqual(filterAfterClose.minX, filterWhileOpen.minX, accuracy: 0.5)

        // 2. Worst-case 3-digit 999 of 999 at 518pt split-pane width keeps NSSearchField >= 180pt & 0.0pt right-cluster shift
        let model = OmniboxPopoverHarnessModel()
        let ui = UIState()
        let session = RecorderSession()
        let (window, _) = hostInWindow(
            OmniboxPopoverHarnessView(model: model, store: store, ui: ui, session: session),
            size: NSSize(width: 518, height: 520),
            sizingOptions: []
        )
        defer { window.orderOut(nil) }

        let root = try XCTUnwrap(window.contentView)
        let idleKey = try omniboxKeyFilterFrame(in: root)
        let idleFilter = try omniboxFilterMenuFrame(in: root)

        model.count = 999
        model.totalCount = 999
        ui.sourceFilter = .system
        ui.categoryFilter = "Mission Control"
        ui.enabledFilter = .enabled
        ui.modifiedOnly = true
        ui.comboFilter = KeyCombo(keyCode: UInt16(kVK_ANSI_W), modifiers: [.control, .option, .shift, .command])
        window.layoutIfNeeded()
        pumpRunLoop(seconds: 0.25)

        let worstSearchField = try XCTUnwrap(
            allSubviews(in: root)
                .compactMap { $0 as? NSSearchField }
                .first(where: { isEffectivelyVisible($0) })
        )
        let worstSearchFrame = worstSearchField.convert(worstSearchField.bounds, to: root)
        XCTAssertGreaterThanOrEqual(
            worstSearchFrame.width,
            180,
            "NSSearchField.bounds.width must stay >= 180pt even at 3-digit 999 of 999 + Clear pill on 518pt split-pane, got \(worstSearchFrame.width)"
        )
        let worstKey = try omniboxKeyFilterFrame(in: root)
        let worstFilter = try omniboxFilterMenuFrame(in: root)
        XCTAssertEqual(worstKey.minX, idleKey.minX, accuracy: 0.5)
        XCTAssertEqual(worstKey.width, 72, accuracy: 1.0)
        XCTAssertEqual(worstFilter.minX, idleFilter.minX, accuracy: 0.5)
        XCTAssertEqual(worstFilter.width, 74, accuracy: 1.0)
        XCTAssertEqual(worstFilter.maxX, idleFilter.maxX, accuracy: 0.5)

        // 3. Real AppKit NSPopover (_NSPopoverWindow) Category NSScrollView non-collapse across All -> App Menus (1 -> 0) -> System -> Custom -> Reset
        ui.clearAllFilters()
        model.count = store.allEntries.count
        model.totalCount = store.allEntries.count
        model.isPopoverPresented = true
        pumpRunLoop(seconds: 0.35)

        func activePopoverWindow() throws -> NSWindow {
            let children = window.childWindows ?? []
            return try XCTUnwrap(
                children.first(where: { $0.isVisible }),
                "Expected visible _NSPopoverWindow attached to host window"
            )
        }

        func visibleCategoryScrollView() throws -> NSScrollView? {
            let popWin = try activePopoverWindow()
            popWin.layoutIfNeeded()
            return allSubviews(in: popWin.contentView)
                .compactMap { $0 as? NSScrollView }
                .first(where: { isEffectivelyVisible($0) })
        }

        func visibleCategoryScrollHeight() throws -> CGFloat? {
            try visibleCategoryScrollView()?.frame.height
        }

        @discardableResult
        func assertCategoryRowScrollerClearance(
            context: String,
            file: StaticString = #filePath,
            line: UInt = #line
        ) throws -> CGFloat {
            let popoverScrollView = try XCTUnwrap(
                try visibleCategoryScrollView(),
                "Expected visible Category NSScrollView in \(context)",
                file: file,
                line: line
            )
            popoverScrollView.layoutSubtreeIfNeeded()
            let docView = try XCTUnwrap(
                popoverScrollView.documentView,
                "Expected documentView inside Category NSScrollView in \(context)",
                file: file,
                line: line
            )
            let allRowButtons = allSubviews(in: docView).filter { view in
                guard view.bounds.height >= 20, view.bounds.width > 30 else {
                    return false
                }
                let typeName = String(describing: type(of: view))
                if typeName == "KeyViewProxy" || typeName == "_FocusRingView" {
                    return true
                }
                return (view is NSButton) && isEffectivelyVisible(view)
            }
            let visibleRowButtons = allRowButtons.filter { view in
                view.convert(view.bounds, to: popoverScrollView).intersects(popoverScrollView.bounds)
            }
            XCTAssertFalse(
                visibleRowButtons.isEmpty,
                "Expected visible category row buttons (_FocusRingView / KeyViewProxy / NSButton) inside popoverScrollView.documentView in \(context)",
                file: file,
                line: line
            )
            let maxAllowedMaxX = popoverScrollView.bounds.width - 12
            var observedWidth: CGFloat = 0
            for button in allRowButtons {
                let rowFrameInScrollView = button.convert(button.bounds, to: popoverScrollView)
                observedWidth = rowFrameInScrollView.width
                XCTAssertEqual(
                    rowFrameInScrollView.height,
                    26,
                    accuracy: 1.0,
                    "Category row height must remain 26pt in \(context)",
                    file: file,
                    line: line
                )
                XCTAssertGreaterThanOrEqual(
                    rowFrameInScrollView.minX,
                    -0.5,
                    "Category row minX must not underflow scrollView leading edge in \(context)",
                    file: file,
                    line: line
                )
                XCTAssertLessThanOrEqual(
                    rowFrameInScrollView.maxX,
                    maxAllowedMaxX,
                    "Category row maxX (\(rowFrameInScrollView.maxX)) must stay <= popoverScrollView.bounds.width - 12 (\(maxAllowedMaxX)) in \(context)",
                    file: file,
                    line: line
                )
            }
            return observedWidth
        }

        // Source: All (8 system groups + 1 global app menu + group headers -> capped at 200pt)
        let allScrollH = try XCTUnwrap(try visibleCategoryScrollHeight())
        XCTAssertEqual(allScrollH, 200, accuracy: 2.0)
        let allRowW = try assertCategoryRowScrollerClearance(context: "Source: All")

        // Source: App Menus (1 item: "Any Application" + "All Applications (1)" -> 54pt)
        ui.sourceFilter = .appMenu
        pumpRunLoop(seconds: 0.3)
        let oneAppScrollH = try XCTUnwrap(try visibleCategoryScrollHeight())
        XCTAssertEqual(oneAppScrollH, 54, accuracy: 2.0)
        try assertCategoryRowScrollerClearance(context: "Source: App Menus (1 item)")

        // Source: App Menus with 0 items -> calm 38pt empty card (no NSScrollView)
        try await store.removeAppMenuShortcut(domain: PreferenceDomains.global, menuTitle: "Lock Screen")
        pumpRunLoop(seconds: 0.3)
        XCTAssertNil(try visibleCategoryScrollHeight())
        XCTAssertGreaterThanOrEqual((try activePopoverWindow()).frame.height, 240)

        // Source: System after 0-item shrunken popover -> MUST expand back to 200pt (never 0pt!)
        ui.sourceFilter = .system
        pumpRunLoop(seconds: 0.3)
        let systemScrollH = try XCTUnwrap(
            try visibleCategoryScrollHeight(),
            "Category NSScrollView must exist under Source: System"
        )
        XCTAssertEqual(
            systemScrollH,
            200,
            accuracy: 2.0,
            "Category NSScrollView must expand to 200pt after 0-item App Menus transition (never collapse to 0pt)"
        )
        let sysRowW = try assertCategoryRowScrollerClearance(context: "Source: System")

        // Selecting a category row (plus a long synthesized title) keeps selection pill & inline badge clear of the scroller lane
        ui.categoryFilter = "Mission Control"
        pumpRunLoop(seconds: 0.2)
        let selectedSysRowW = try assertCategoryRowScrollerClearance(context: "Source: System (Mission Control selected)")
        XCTAssertEqual(selectedSysRowW, sysRowW, accuracy: 0.5)
        ui.categoryFilter = nil
        pumpRunLoop(seconds: 0.2)

        // Source: Custom (0 items -> empty card, then 2 distinct action kinds -> 82pt)
        ui.sourceFilter = .custom
        pumpRunLoop(seconds: 0.3)
        XCTAssertNil(try visibleCategoryScrollHeight())

        try store.addCustomHotkey(CustomHotkey(
            name: "Launch Finder",
            combo: nil,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
        ))
        try store.addCustomHotkey(CustomHotkey(
            name: "Echo Script",
            combo: nil,
            action: HotkeyAction(kind: .shellScript, value: "echo ok")
        ))
        pumpRunLoop(seconds: 0.3)
        let customScrollH = try XCTUnwrap(try visibleCategoryScrollHeight())
        XCTAssertEqual(customScrollH, 82, accuracy: 2.0)
        try assertCategoryRowScrollerClearance(context: "Source: Custom (2 items)")

        // Long synthesized category name truncates cleanly at 26pt without pushing badge or row into scroller lane
        ui.categoryFilter = "Extremely Long Custom Category Name That Must Truncate Before Inline Count Badge"
        pumpRunLoop(seconds: 0.2)
        try assertCategoryRowScrollerClearance(context: "Long category truncation + inline badge")

        // Reset back to Source: All from narrower 82pt list -> expands back to 200pt
        ui.clearAllFilters()
        pumpRunLoop(seconds: 0.3)
        let resetScrollH = try XCTUnwrap(try visibleCategoryScrollHeight())
        XCTAssertEqual(resetScrollH, 200, accuracy: 2.0)
        let resetRowW = try assertCategoryRowScrollerClearance(context: "Reset to Source: All")
        XCTAssertEqual(resetRowW, allRowW, accuracy: 0.5)
    }
}
