import AppKit
import Carbon.HIToolbox
import SwiftUI
import XCTest
@testable import ShortcutManager

@MainActor
final class UILayoutGeometryTests: XCTestCase {
    private func pumpRunLoop(seconds: TimeInterval = 0.25) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
    }

    private func hostInWindow<V: View>(
        _ rootView: V,
        size: NSSize,
        styleMask: NSWindow.StyleMask = [.titled, .closable, .resizable],
        sizingOptions: NSHostingSizingOptions = [.minSize, .intrinsicContentSize]
    ) -> (window: NSWindow, controller: NSHostingController<V>) {
        let controller = NSHostingController(rootView: rootView)
        controller.sizingOptions = sizingOptions
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 100, y: 100), size: size),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        window.contentViewController = controller
        window.setContentSize(size)
        window.orderBack(nil)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        pumpRunLoop()
        window.layoutIfNeeded()
        window.displayIfNeeded()
        return (window, controller)
    }

    private func allSubviews(in root: NSView?) -> [NSView] {
        guard let root else { return [] }
        return [root] + root.subviews.flatMap { allSubviews(in: $0) }
    }

    private func tableViews(in root: NSView?) -> [NSTableView] {
        allSubviews(in: root).compactMap { $0 as? NSTableView }
    }

    private func isEffectivelyVisible(_ view: NSView) -> Bool {
        var current: NSView? = view
        while let v = current {
            if v.isHidden || v.alphaValue <= 0.01 {
                return false
            }
            current = v.superview
        }
        return true
    }

    private func buttonBoundsFrames(in root: NSView?) -> [NSRect] {
        guard let root else { return [] }
        return allSubviews(in: root)
            .filter { String(describing: type(of: $0)) == "KeyViewProxy" && $0.frame.height >= 20 && $0.frame.width > 30 }
            .map { $0.convert($0.bounds, to: root) }
            .sorted { ($0.minY, $0.minX) < ($1.minY, $1.minX) }
    }

    private func textWidth(_ title: String) -> CGFloat {
        (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width
    }

    func testMainViewWindowMinSizeAndNameColumnWidth() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutMainView")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        let ui = UIState()
        let (window, _) = hostInWindow(
            MainView()
                .environment(store)
                .environment(ui),
            size: NSSize(width: 1080, height: 560)
        )
        defer { window.orderOut(nil) }

        XCTAssertGreaterThanOrEqual(window.minSize.width, 1020)
        XCTAssertGreaterThanOrEqual(window.minSize.height, 560)

        window.setContentSize(NSSize(width: max(1080, window.minSize.width), height: max(560, window.minSize.height)))
        pumpRunLoop(seconds: 0.25)
        window.layoutIfNeeded()

        let tables = tableViews(in: window.contentView)
        let entriesTable = try XCTUnwrap(tables.first(where: { $0.tableColumns.count >= 5 }))
        let nameColumn = try XCTUnwrap(entriesTable.tableColumns.first(where: { $0.title == "Name" }))
        XCTAssertGreaterThanOrEqual(nameColumn.width, 180, "Name column should remain >= 180pt at min window width")
    }

    func testSystemShortcutDetailViewAt360WidthDoesNotTruncateResetButton() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutSystemDetail")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        let customizedEntry = ShortcutEntry(
            source: .system(id: 64),
            title: "Show Spotlight search",
            category: "Spotlight",
            combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]),
            isEnabled: true,
            isCustomized: true,
            defaultCombo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.command]),
            isReadOnly: false
        )

        let (window, _) = hostInWindow(
            SystemShortcutDetailView(entry: customizedEntry)
                .environment(store),
            size: NSSize(width: 360, height: 560),
            sizingOptions: []
        )
        defer { window.orderOut(nil) }

        let contentView = try XCTUnwrap(window.contentView)
        // Below the header & recorder row, the customized section renders "Reset to macOS Default".
        let buttonFrames = buttonBoundsFrames(in: contentView)
        let resetFrame = try XCTUnwrap(
            buttonFrames.max(by: { $0.minY < $1.minY }),
            "Expected Reset to macOS Default button frame in SystemShortcutDetailView"
        )
        let expectedWidth = textWidth("Reset to macOS Default")
        XCTAssertGreaterThanOrEqual(
            resetFrame.width,
            expectedWidth + 16,
            "Reset to macOS Default button (\(resetFrame.width)pt) must not truncate at 360pt detail width (text \(expectedWidth)pt)"
        )
        XCTAssertLessThanOrEqual(resetFrame.maxX, 360)
    }

    func testSettingsViewAtMinWidthHasNoOverflowAndFitsTabs() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutSettings")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()
        try await store.createBackup(reason: "Pre-layout snapshot")

        let (window, _) = hostInWindow(
            SettingsView()
                .environment(store)
                .environment(UIState()),
            size: NSSize(width: 580, height: 480),
            sizingOptions: [.minSize, .intrinsicContentSize, .maxSize]
        )
        defer { window.orderOut(nil) }

        XCTAssertEqual(window.minSize.width, 580, accuracy: 1)
        XCTAssertEqual(window.maxSize.width, 580, accuracy: 1)
        XCTAssertGreaterThanOrEqual(window.minSize.height, 480)

        let titlebarAndContentViews = allSubviews(in: window.contentView?.superview)
        let visibleClippedIndicators = titlebarAndContentViews.filter {
            String(describing: type(of: $0)).contains("ClippedItemsIndicator") && isEffectivelyVisible($0)
        }
        XCTAssertTrue(
            visibleClippedIndicators.isEmpty,
            "SettingsView must not show >> toolbar overflow indicator at 580pt width"
        )

        if let tabControl = titlebarAndContentViews.compactMap({ $0 as? NSSegmentedControl }).first {
            XCTAssertEqual(tabControl.segmentCount, 5)
            XCTAssertLessThanOrEqual(tabControl.frame.width, 580)
            XCTAssertGreaterThanOrEqual(tabControl.frame.width + 1, tabControl.fittingSize.width)
        }

        let (backupsWindow, _) = hostInWindow(
            BackupsSettingsTab(presentedError: .constant(nil))
                .environment(store),
            size: NSSize(width: 580, height: 480),
            sizingOptions: []
        )
        defer { backupsWindow.orderOut(nil) }

        let backupsContent = try XCTUnwrap(backupsWindow.contentView)
        let headerButtons = buttonBoundsFrames(in: backupsContent)
        XCTAssertGreaterThanOrEqual(headerButtons.count, 2)
        // Header row has "Reveal in Finder" and "Create Snapshot Now" side-by-side without overlap or truncation.
        let revealFrame = headerButtons[0]
        let snapshotFrame = headerButtons[1]
        XCTAssertGreaterThanOrEqual(revealFrame.width, textWidth("Reveal in Finder") + 16)
        XCTAssertGreaterThanOrEqual(snapshotFrame.width, textWidth("Create Snapshot Now") + 16)
        XCTAssertLessThanOrEqual(revealFrame.maxX, snapshotFrame.minX)
        XCTAssertLessThanOrEqual(snapshotFrame.maxX, 580)

        let rowFocusRings = allSubviews(in: backupsContent)
            .filter { String(describing: type(of: $0)) == "_FocusRingView" }
            .map { $0.convert($0.bounds, to: backupsContent) }
            .filter { $0.minY > 50 && $0.minY < 380 }
            .sorted { ($0.minY, $0.minX) < ($1.minY, $1.minX) }
        let restoreFrame = try XCTUnwrap(rowFocusRings.first, "Expected Restore… row button frame")
        XCTAssertGreaterThanOrEqual(restoreFrame.width, textWidth("Restore…") + 16)
        XCTAssertGreaterThanOrEqual(rowFocusRings.count, 2)
        if rowFocusRings.count >= 2 {
            let inspectFrame = rowFocusRings[1]
            XCTAssertGreaterThanOrEqual(inspectFrame.width, textWidth("Inspect…") + 16)
            XCTAssertLessThanOrEqual(restoreFrame.maxX, inspectFrame.minX)
        }

        let footerButtons = buttonBoundsFrames(in: backupsContent)
            .filter { $0.minY >= 380 }
            .sorted { $0.minX < $1.minX }
        XCTAssertGreaterThanOrEqual(footerButtons.count, 2)
        if footerButtons.count >= 2 {
            XCTAssertGreaterThanOrEqual(footerButtons[0].width, textWidth("Compare Snapshots…") + 16)
            XCTAssertGreaterThanOrEqual(footerButtons[1].width, textWidth("Refresh") + 16)
            XCTAssertLessThanOrEqual(footerButtons[0].maxX, footerButtons[1].minX)
            XCTAssertLessThanOrEqual(footerButtons[1].maxX, 580)
        }
    }

    func testBackupInspectorAndDiffSheetsFitMinimumBounds() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutBackupSheets")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()
        try await store.createBackup(reason: "Inspector layout baseline")
        let snapshot = try XCTUnwrap(store.backups.first)

        let (inspectorWindow, _) = hostInWindow(
            BackupInspectorSheet(backup: snapshot, onCompare: { _ in }, onRestore: { _ in })
                .environment(store),
            size: NSSize(width: 620, height: 460)
        )
        defer { inspectorWindow.orderOut(nil) }
        XCTAssertGreaterThanOrEqual(inspectorWindow.minSize.width, 620)
        XCTAssertGreaterThanOrEqual(inspectorWindow.minSize.height, 460)

        let inspectorButtons = buttonBoundsFrames(in: inspectorWindow.contentView)
            .filter { $0.minY >= 390 }
            .sorted { $0.minX < $1.minX }
        XCTAssertEqual(inspectorButtons.count, 3)
        for (frame, title) in zip(inspectorButtons, ["Compare…", "Restore…", "Done"]) {
            XCTAssertGreaterThanOrEqual(frame.width, textWidth(title) + 16)
        }
        XCTAssertLessThanOrEqual(inspectorButtons[2].maxX, 620)

        let (diffWindow, _) = hostInWindow(
            BackupDiffSheet(initialBaselineID: snapshot.id, initialTarget: .currentLive)
                .environment(store),
            size: NSSize(width: 640, height: 460)
        )
        defer { diffWindow.orderOut(nil) }
        XCTAssertGreaterThanOrEqual(diffWindow.minSize.width, 640)
        XCTAssertGreaterThanOrEqual(diffWindow.minSize.height, 460)

        let diffDoneButton = try XCTUnwrap(
            buttonBoundsFrames(in: diffWindow.contentView).max(by: { $0.minY < $1.minY })
        )
        XCTAssertGreaterThanOrEqual(diffDoneButton.width, textWidth("Done") + 16)
        XCTAssertLessThanOrEqual(diffDoneButton.maxX, 640)
    }

    func testMenuBarViewAt360WidthIsCompactAndBounded() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutMenuBar")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        let sparseHost = NSHostingView(
            rootView: MenuBarView()
                .environment(store)
                .environment(UIState())
        )
        let sparseSize = sparseHost.fittingSize
        XCTAssertEqual(sparseSize.width, 360, accuracy: 1)
        XCTAssertLessThan(sparseSize.height, 260)

        let (sparseWindow, _) = hostInWindow(
            MenuBarView()
                .environment(store)
                .environment(UIState()),
            size: sparseSize,
            styleMask: [.borderless],
            sizingOptions: [.intrinsicContentSize]
        )
        defer { sparseWindow.orderOut(nil) }

        let sparseContent = try XCTUnwrap(sparseWindow.contentView)
        let footerFrames = buttonBoundsFrames(in: sparseContent)
            .filter { $0.minY >= sparseSize.height - 50 }
            .sorted { $0.minX < $1.minX }
        XCTAssertEqual(footerFrames.count, 3)
        let expectedTitles = ["Open Shortcut Manager", "Settings…", "Quit"]
        for (frame, title) in zip(footerFrames, expectedTitles) {
            XCTAssertGreaterThanOrEqual(
                frame.width,
                textWidth(title) + 16,
                "\(title) footer button must not truncate in MenuBarView"
            )
        }
        XCTAssertLessThanOrEqual(footerFrames[0].maxX, footerFrames[1].minX)
        XCTAssertLessThanOrEqual(footerFrames[1].maxX, footerFrames[2].minX)
        XCTAssertLessThanOrEqual(footerFrames[2].maxX, 360)

        for index in 0..<8 {
            try store.addCustomHotkey(CustomHotkey(
                name: "Very Long Custom Action Title \(index) That Should Truncate Gracefully",
                combo: KeyCombo(keyCode: UInt16(kVK_ANSI_A + index), modifiers: [.control, .option, .command]),
                action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
            ))
        }
        store.backgroundError = PresentableError(title: "Error", message: "Sample long background warning message that wraps cleanly.")
        store.lastActionFeedback = ActionFeedback(message: "Executed Very Long Custom Action Title 0 successfully", isError: false)

        let denseHost = NSHostingView(
            rootView: MenuBarView()
                .environment(store)
                .environment(UIState())
        )
        let denseSize = denseHost.fittingSize
        XCTAssertEqual(denseSize.width, 360, accuracy: 1)
        XCTAssertLessThanOrEqual(denseSize.height, 560)
    }

    func testImportProfileAndCreationSheetsFitMinimumBounds() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutSheets")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        let profileURL = tempDir.appendingPathComponent("profile.json")
        let sampleProfile = ShortcutProfile(
            system: [],
            appMenus: [
                ShortcutProfile.AppMenuItem(
                    domain: "com.apple.Safari",
                    menuTitle: "Show Web Inspector",
                    keyEquivalent: "~@i"
                )
            ],
            custom: []
        )
        try ProfileCodec.encode(sampleProfile).write(to: profileURL)

        let (importWindow, _) = hostInWindow(
            ImportProfileSheet(fileURL: profileURL)
                .environment(store),
            size: NSSize(width: 660, height: 480)
        )
        defer { importWindow.orderOut(nil) }

        XCTAssertLessThanOrEqual(importWindow.minSize.width, 660)
        XCTAssertLessThanOrEqual(importWindow.minSize.height, 480)

        let customSheetHost = NSHostingView(
            rootView: NewCustomHotkeySheet()
                .environment(store)
                .environment(UIState())
        )
        XCTAssertLessThanOrEqual(customSheetHost.fittingSize.height, 540)

        let appMenuSheetHost = NSHostingView(
            rootView: NewAppMenuShortcutSheet(initialDomain: nil)
                .environment(store)
                .environment(UIState())
        )
        XCTAssertLessThanOrEqual(appMenuSheetHost.fittingSize.height, 540)
    }

    func testNarrowMultiLineBannersAndFormLabelsWrapWithoutClipping() async throws {
        let longMessage = "This is a long warning banner message describing an action that could not be completed automatically."
        let longRecovery = "Please review your settings and try again after quitting any background helper processes."
        let narrowBannerHost = NSHostingView(
            rootView: StatusBanner(
                severity: .warning,
                message: longMessage,
                recovery: longRecovery,
                actionTitle: "Retry",
                action: {}
            )
            .frame(width: 280)
        )
        let bannerSize = narrowBannerHost.fittingSize
        XCTAssertLessThanOrEqual(bannerSize.width, 281)
        XCTAssertGreaterThan(bannerSize.height, 60, "StatusBanner message and recovery must wrap across multiple lines at 280pt")

        let importBannerHost = NSHostingView(
            rootView: ImportWarningsBanner(
                hasBlockedItems: true,
                hasExecutableScripts: true,
                hasLocalFiles: true,
                hasMultiLineScripts: true,
                hasCollisions: true,
                hasOtherSkippedItems: true,
                hasEnabledGuardedActions: true,
                isInspectorExpanded: false,
                scriptPolicy: .constant(.disableGuarded)
            )
            .frame(width: 340)
        )
        let importBannerSize = importBannerHost.fittingSize
        XCTAssertLessThanOrEqual(importBannerSize.width, 341)
        XCTAssertGreaterThan(importBannerSize.height, 220, "ImportWarningsBanner labels must wrap vertically at 340pt")

        let tempDir = try TemporaryDirectory(prefix: "UILayoutFormWrap")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        let invalidURLHotkey = CustomHotkey(
            name: "Blocked URL",
            combo: nil,
            action: HotkeyAction(kind: .openURL, value: "/Applications/Safari.app")
        )
        let formHost = NSHostingView(
            rootView: CustomHotkeyFormFields(
                hotkey: .constant(invalidURLHotkey),
                excludingEntryID: nil,
                shortcutsList: []
            )
            .environment(store)
            .frame(width: 340)
        )
        let formSize = formHost.fittingSize
        XCTAssertLessThanOrEqual(formSize.width, 341)
        XCTAssertGreaterThan(formSize.height, 220)
    }

    // MARK: - Phase 3 Dynamic Alignment & Geometry Tests

    private func focusRingFrames(in root: NSView?) -> [NSRect] {
        guard let root else { return [] }
        return allSubviews(in: root)
            .filter { String(describing: type(of: $0)) == "_FocusRingView" }
            .map { $0.convert($0.bounds, to: root) }
            .sorted { ($0.minY, $0.minX) < ($1.minY, $1.minX) }
    }

    private func recorderButtonFrame(in root: NSView?) throws -> NSRect {
        let frames = buttonBoundsFrames(in: root).filter { $0.width >= 150 && $0.height >= 22 }
        return try XCTUnwrap(frames.first, "Expected ShortcutRecorderView button frame in \(String(describing: root))")
    }

    private func omniboxKeyFilterFrame(in root: NSView?) throws -> NSRect {
        let searchFrame: NSRect = if let searchField = allSubviews(in: root)
            .compactMap({ $0 as? NSSearchField })
            .first(where: { isEffectivelyVisible($0) }) {
            searchField.convert(searchField.bounds, to: root)
        } else {
            .zero
        }
        let frames = buttonBoundsFrames(in: root).filter {
            $0.width >= 68 && $0.width <= 84 && $0.height >= 20 && $0.minX >= searchFrame.maxX - 1
        }
        return try XCTUnwrap(frames.min(by: { $0.minX < $1.minX }), "Expected Omnibox Key filter button frame in \(String(describing: root))")
    }

    private func omniboxFilterMenuFrame(in root: NSView?) throws -> NSRect {
        let keyFrame = try omniboxKeyFilterFrame(in: root)
        let frames = buttonBoundsFrames(in: root).filter {
            $0.width >= 68 && $0.width <= 84
                && $0.height >= 20
                && $0.minX >= keyFrame.maxX - 1
                && abs($0.midY - keyFrame.midY) <= 4
        }
        return try XCTUnwrap(
            frames.min(by: { $0.minX < $1.minX }),
            "Expected Omnibox + Filter menu button frame in \(String(describing: root))"
        )
    }

    func testRecorderButtonDoesNotShiftInsideGroupedFormsDuringDynamicStates() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutRecorderStability")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        let strictInterpreter = KeyEventInterpreter(requireModifier: true, allowFunctionModifier: false)

        // 1. SystemShortcutDetailView at 360pt width: idle -> recording (reserved hint) -> validation error -> conflict warning
        let systemEntry = try XCTUnwrap(store.entry(id: ShortcutEntry.id(forSystem: 79)))
        let sysSession = RecorderSession()
        let (sysWindow, _) = hostInWindow(
            SystemShortcutDetailView(entry: systemEntry, recorderSession: sysSession)
                .environment(store),
            size: NSSize(width: 360, height: 560),
            sizingOptions: []
        )
        defer { sysWindow.orderOut(nil) }

        let sysInitialFrame = try recorderButtonFrame(in: sysWindow.contentView)
        let sysSizeBefore = sysWindow.contentView?.fittingSize ?? .zero

        // Start recording -> reserved hint appears in ShortcutRecorderFeedbackView below LabeledContent
        sysSession.start(store: store, interpreter: strictInterpreter) { _ in }
        pumpRunLoop()
        XCTAssertTrue(sysSession.isRecording)
        let sysRecordingFrame = try recorderButtonFrame(in: sysWindow.contentView)
        XCTAssertEqual(sysRecordingFrame.minX, sysInitialFrame.minX, accuracy: 0.5)
        XCTAssertEqual(sysRecordingFrame.minY, sysInitialFrame.minY, accuracy: 0.5)
        XCTAssertEqual(sysRecordingFrame.width, sysInitialFrame.width, accuracy: 0.5)

        // Trigger validation error (bare 'a' while strict modifier required)
        _ = sysSession.handleKeyInput(
            KeyEventInput(keyCode: UInt16(kVK_ANSI_A), modifiers: []),
            store: store,
            interpreter: strictInterpreter,
            beep: {},
            onCommit: { _ in }
        )
        pumpRunLoop()
        XCTAssertNotNil(sysSession.validationMessage)
        let sysInvalidFrame = try recorderButtonFrame(in: sysWindow.contentView)
        XCTAssertEqual(sysInvalidFrame.minX, sysInitialFrame.minX, accuracy: 0.5)
        XCTAssertEqual(sysInvalidFrame.minY, sysInitialFrame.minY, accuracy: 0.5)
        XCTAssertEqual(sysInvalidFrame.width, sysInitialFrame.width, accuracy: 0.5)

        // Stop recording and add a conflicting custom hotkey on systemEntry's combo
        sysSession.stop(store: store)
        pumpRunLoop()
        if let combo = systemEntry.combo {
            try store.addCustomHotkey(CustomHotkey(
                name: "Conflicting Action",
                combo: combo,
                action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
            ))
            pumpRunLoop()
            let sysConflictFrame = try recorderButtonFrame(in: sysWindow.contentView)
            XCTAssertEqual(sysConflictFrame.minX, sysInitialFrame.minX, accuracy: 0.5)
            XCTAssertEqual(sysConflictFrame.minY, sysInitialFrame.minY, accuracy: 0.5)
            XCTAssertEqual(sysConflictFrame.width, sysInitialFrame.width, accuracy: 0.5)
        }
        _ = sysSizeBefore

        // 2. CustomHotkeyFormFields inside grouped Form at 360pt width:
        //    empty combo warning -> recording -> validation error -> conflict warning
        let conflictCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .option])
        try store.addCustomHotkey(CustomHotkey(
            name: "Existing Conflict",
            combo: conflictCombo,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
        ))
        final class CustomBox {
            var value = CustomHotkey(
                name: "Draft",
                combo: nil,
                action: HotkeyAction(kind: .openURL, value: "https://example.com")
            )
        }
        let customBox = CustomBox()
        let customBinding = Binding(get: { customBox.value }, set: { customBox.value = $0 })
        let customSession = RecorderSession()
        let (customWindow, customController) = hostInWindow(
            CustomHotkeyFormFields(
                hotkey: customBinding,
                excludingEntryID: nil,
                shortcutsList: [],
                recorderSession: customSession
            )
            .environment(store),
            size: NSSize(width: 360, height: 520),
            sizingOptions: []
        )
        defer { customWindow.orderOut(nil) }

        let customInitialFrame = try recorderButtonFrame(in: customWindow.contentView)
        customSession.start(store: store, interpreter: strictInterpreter) { _ in }
        pumpRunLoop()
        let customRecordingFrame = try recorderButtonFrame(in: customWindow.contentView)
        XCTAssertEqual(customRecordingFrame.minX, customInitialFrame.minX, accuracy: 0.5)
        XCTAssertEqual(customRecordingFrame.minY, customInitialFrame.minY, accuracy: 0.5)

        _ = customSession.handleKeyInput(
            KeyEventInput(keyCode: UInt16(kVK_ANSI_A), modifiers: []),
            store: store,
            interpreter: strictInterpreter,
            beep: {},
            onCommit: { _ in }
        )
        pumpRunLoop()
        let customInvalidFrame = try recorderButtonFrame(in: customWindow.contentView)
        XCTAssertEqual(customInvalidFrame.minX, customInitialFrame.minX, accuracy: 0.5)
        XCTAssertEqual(customInvalidFrame.minY, customInitialFrame.minY, accuracy: 0.5)

        customSession.stop(store: store)
        customBox.value.combo = conflictCombo
        customController.rootView = CustomHotkeyFormFields(
            hotkey: customBinding,
            excludingEntryID: nil,
            shortcutsList: [],
            recorderSession: customSession
        )
        .environment(store)
        pumpRunLoop()
        let customConflictFrame = try recorderButtonFrame(in: customWindow.contentView)
        XCTAssertEqual(customConflictFrame.minX, customInitialFrame.minX, accuracy: 0.5)
        XCTAssertEqual(customConflictFrame.minY, customInitialFrame.minY, accuracy: 0.5)

        // 3. AppMenuShortcutFormFields at 360pt width: recording + titleError + validation error + conflict
        final class AppMenuBox {
            var domain = PreferenceDomains.global
            var title = "File > "
            var fullPath = true
            var combo: KeyCombo? = nil
        }
        let menuBox = AppMenuBox()
        let menuSession = RecorderSession()
        let menuBinding = AppMenuShortcutFormFields(
            domain: Binding(get: { menuBox.domain }, set: { menuBox.domain = $0 }),
            menuTitle: Binding(get: { menuBox.title }, set: { menuBox.title = $0 }),
            useFullPath: Binding(get: { menuBox.fullPath }, set: { menuBox.fullPath = $0 }),
            combo: Binding(get: { menuBox.combo }, set: { menuBox.combo = $0 }),
            excludingEntryID: nil,
            recorderSession: menuSession,
            onPickFromRunningApp: {}
        )
        let (menuWindow, _) = hostInWindow(
            menuBinding.environment(store),
            size: NSSize(width: 360, height: 460),
            sizingOptions: []
        )
        defer { menuWindow.orderOut(nil) }

        let menuInitialFrame = try recorderButtonFrame(in: menuWindow.contentView)
        menuSession.start(store: store, interpreter: strictInterpreter) { _ in }
        pumpRunLoop()
        let menuRecordingFrame = try recorderButtonFrame(in: menuWindow.contentView)
        XCTAssertEqual(menuRecordingFrame.minX, menuInitialFrame.minX, accuracy: 0.5)
        XCTAssertEqual(menuRecordingFrame.minY, menuInitialFrame.minY, accuracy: 0.5)
        menuSession.stop(store: store)
        pumpRunLoop()
    }

    func testStatusBannerAlignmentAndSheetBottomPadding() async throws {
        // 1. Single-line StatusBanner alignment at 520pt width
        let (singleWindow, _) = hostInWindow(
            StatusBanner(
                severity: .warning,
                message: "Custom hotkeys are paused.",
                actionTitle: "Resume",
                action: {}
            )
            .frame(width: 520),
            size: NSSize(width: 520, height: 48),
            styleMask: [.borderless],
            sizingOptions: [.intrinsicContentSize]
        )
        defer { singleWindow.orderOut(nil) }

        let singleContentHeight = singleWindow.contentView?.frame.height ?? 0
        let singleButtonFrame = try XCTUnwrap(focusRingFrames(in: singleWindow.contentView).first)
        XCTAssertEqual(singleButtonFrame.midY, singleContentHeight / 2.0, accuracy: 3.0)
        XCTAssertGreaterThanOrEqual(singleButtonFrame.width, textWidth("Resume") + 10)

        // 2. Multi-line StatusBanner at 280pt width keeps action button aligned near top line
        let (multiWindow, _) = hostInWindow(
            StatusBanner(
                severity: .warning,
                message: "This is a long warning banner message describing an action that could not be completed automatically.",
                recovery: "Please review your settings and try again later.",
                actionTitle: "Retry",
                action: {}
            )
            .frame(width: 280),
            size: NSSize(width: 280, height: 120),
            styleMask: [.borderless],
            sizingOptions: [.intrinsicContentSize]
        )
        defer { multiWindow.orderOut(nil) }

        let multiContentHeight = multiWindow.contentView?.frame.height ?? 0
        XCTAssertGreaterThan(multiContentHeight, 60)
        let multiButtonFrame = try XCTUnwrap(focusRingFrames(in: multiWindow.contentView).first)
        XCTAssertLessThan(multiButtonFrame.minY, multiContentHeight * 0.4, "Multi-line banner action button should align near top line")

        // 3. Sheet error banners keep vertical breathing room above footer Divider/buttons (no 0pt bottom flush seam)
        let tempDir = try TemporaryDirectory(prefix: "UILayoutSheetBanner")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        let baseCustomHost = NSHostingView(
            rootView: NewCustomHotkeySheet()
                .environment(store)
                .environment(UIState())
        )
        let errorCustomHost = NSHostingView(
            rootView: NewCustomHotkeySheet(initialErrorMessage: "Simulated creation failure")
                .environment(store)
                .environment(UIState())
        )
        XCTAssertLessThanOrEqual(baseCustomHost.fittingSize.height, 540)
        XCTAssertLessThanOrEqual(errorCustomHost.fittingSize.height, 540)

        let baseMenuHost = NSHostingView(
            rootView: NewAppMenuShortcutSheet(initialDomain: nil)
                .environment(store)
                .environment(UIState())
        )
        let errorMenuHost = NSHostingView(
            rootView: NewAppMenuShortcutSheet(initialDomain: nil, initialErrorMessage: "Simulated menu error")
                .environment(store)
                .environment(UIState())
        )
        XCTAssertLessThanOrEqual(baseMenuHost.fittingSize.height, 540)
        XCTAssertLessThanOrEqual(errorMenuHost.fittingSize.height, 540)
    }

    func testSheetFootersPinnedInEmptyAndErrorStates() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutPinnedFooters")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        // 1. RunningAppMenuPickerSheet in non-running / denied state keeps Cancel pinned at bottom
        let (pickerWindow, _) = hostInWindow(
            RunningAppMenuPickerSheet(bundleID: "com.example.NotRunningApp") { _ in },
            size: NSSize(width: 520, height: 420),
            sizingOptions: []
        )
        defer { pickerWindow.orderOut(nil) }
        let pickerCancelFrame = try XCTUnwrap(
            buttonBoundsFrames(in: pickerWindow.contentView).max(by: { $0.minY < $1.minY })
        )
        XCTAssertGreaterThanOrEqual(pickerCancelFrame.maxY, 370)

        // 2. ImportProfileSheet with missing file error keeps Cancel pinned at bottom
        let missingURL = tempDir.appendingPathComponent("missing.json")
        let (errorImportWindow, _) = hostInWindow(
            ImportProfileSheet(fileURL: missingURL)
                .environment(store),
            size: NSSize(width: 660, height: 480),
            sizingOptions: []
        )
        defer { errorImportWindow.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(200))
        pumpRunLoop()
        let errorCancelFrame = try XCTUnwrap(
            buttonBoundsFrames(in: errorImportWindow.contentView).max(by: { $0.minY < $1.minY })
        )
        XCTAssertGreaterThanOrEqual(errorCancelFrame.maxY, 430)

        // 3. ImportProfileSheet with empty changes keeps Cancel pinned at bottom
        let emptyURL = tempDir.appendingPathComponent("empty.json")
        try ProfileCodec.encode(ShortcutProfile()).write(to: emptyURL)
        let (emptyImportWindow, _) = hostInWindow(
            ImportProfileSheet(fileURL: emptyURL)
                .environment(store),
            size: NSSize(width: 660, height: 480),
            sizingOptions: []
        )
        defer { emptyImportWindow.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(200))
        pumpRunLoop()
        let emptyCancelFrame = try XCTUnwrap(
            buttonBoundsFrames(in: emptyImportWindow.contentView).max(by: { $0.minY < $1.minY })
        )
        XCTAssertGreaterThanOrEqual(emptyCancelFrame.maxY, 430)

        // 4. ExportProfileSheet renders with proper width and non-collapsed form height
        let exportHost = NSHostingView(
            rootView: ExportProfileSheet()
                .environment(store)
        )
        XCTAssertEqual(exportHost.fittingSize.width, 440, accuracy: 2)
        XCTAssertGreaterThanOrEqual(exportHost.fittingSize.height, 240)
    }

    func testCheatSheetHeaderDoesNotClipCloseHintWithVeryLongAppName() async throws {
        let items = [
            MenuItemInfo(
                path: ["File", "Export Very Long Menu Path For Testing Truncation"],
                combo: KeyCombo(keyCode: UInt16(kVK_ANSI_E), modifiers: [.command, .shift]),
                isEnabled: true
            )
        ]
        let shortHost = NSHostingView(
            rootView: CheatSheetView(
                appName: "Safari",
                appIcon: nil,
                items: items,
                isPreview: true,
                onClose: {}
            )
            .frame(width: 600, height: 340)
        )
        let longHost = NSHostingView(
            rootView: CheatSheetView(
                appName: "Extremely Long Enterprise Application Name That Must Truncate Gracefully",
                appIcon: nil,
                items: items,
                isPreview: true,
                onClose: {}
            )
            .frame(width: 600, height: 340)
        )
        XCTAssertLessThanOrEqual(longHost.fittingSize.width, 601)
        XCTAssertEqual(longHost.fittingSize.width, shortHost.fittingSize.width, accuracy: 1)

        let (shortWindow, _) = hostInWindow(
            CheatSheetView(appName: "Safari", appIcon: nil, items: items, isPreview: true, onClose: {}),
            size: NSSize(width: 600, height: 340),
            styleMask: [.borderless],
            sizingOptions: []
        )
        defer { shortWindow.orderOut(nil) }
        let (longWindow, _) = hostInWindow(
            CheatSheetView(
                appName: "Extremely Long Enterprise Application Name That Must Truncate Gracefully",
                appIcon: nil,
                items: items,
                isPreview: true,
                onClose: {}
            ),
            size: NSSize(width: 600, height: 340),
            styleMask: [.borderless],
            sizingOptions: []
        )
        defer { longWindow.orderOut(nil) }

        let shortCloseFocus = try XCTUnwrap(focusRingFrames(in: shortWindow.contentView).first)
        let longCloseFocus = try XCTUnwrap(focusRingFrames(in: longWindow.contentView).first)
        XCTAssertEqual(longCloseFocus.minX, shortCloseFocus.minX, accuracy: 0.5)
        XCTAssertEqual(longCloseFocus.width, shortCloseFocus.width, accuracy: 0.5)
        XCTAssertLessThanOrEqual(longCloseFocus.maxX, 600)
    }

    func testCustomHotkeyDetailGeneralSettingsAndMainViewStackedBannersGeometry() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutDetailAndBanners")
        defer { tempDir.cleanup() }
        final class DuplicateHotKeyRegistry: HotKeyRegistering {
            private var seen = Set<KeyCombo>()
            private var next: UInt32 = 1
            func register(_ combo: KeyCombo, handler: @escaping () -> Void) throws -> UInt32 {
                if !seen.insert(combo).inserted { throw HotKeyCenter.RegistrationError.alreadyRegisteredInApp }
                defer { next += 1 }
                return next
            }
            func unregister(_ token: UInt32) {}
        }
        let store = ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: InMemoryPreferencesBackend.seededBaseline(),
            liveHotkeys: true,
            hotKeyRegistry: DuplicateHotKeyRegistry()
        )
        await store.reloadAll()

        let dup = KeyCombo(keyCode: UInt16(kVK_ANSI_D), modifiers: [.control, .option])
        let hk1 = CustomHotkey(name: "First", combo: dup, action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder"))
        let hk2 = CustomHotkey(
            name: "Very Long Custom Global Hotkey Name That Wraps Cleanly",
            combo: dup,
            action: HotkeyAction(kind: .shellScript, value: "echo hello")
        )
        try store.addCustomHotkey(hk1)
        try store.addCustomHotkey(hk2)
        store.lastActionFeedback = ActionFeedback(message: "Ran script", isError: false, hotkeyID: hk2.id)

        // 1. CustomHotkeyDetailView at 340pt narrow detail width: Delete, Test Action, and Save Changes unclipped
        let (detailWindow, _) = hostInWindow(
            CustomHotkeyDetailView(hotkey: hk2)
                .environment(store)
                .environment(UIState()),
            size: NSSize(width: 340, height: 540),
            sizingOptions: []
        )
        defer { detailWindow.orderOut(nil) }

        let detailButtons = buttonBoundsFrames(in: detailWindow.contentView)
        let deleteFrame = try XCTUnwrap(detailButtons.min(by: { $0.minY < $1.minY }))
        XCTAssertLessThanOrEqual(deleteFrame.maxX, 340)
        XCTAssertGreaterThanOrEqual(deleteFrame.width, textWidth("Delete") + 16)
        let testFrame = try XCTUnwrap(detailButtons.max(by: { $0.minY < $1.minY }))
        XCTAssertGreaterThanOrEqual(testFrame.width, textWidth("Test Action") + 16)
        XCTAssertLessThanOrEqual(testFrame.maxX, 340)

        // 2. GeneralSettingsTab renders cleanly at 580x480 without horizontal overflow
        let (generalWindow, _) = hostInWindow(
            GeneralSettingsTab()
                .environment(store),
            size: NSSize(width: 580, height: 480),
            sizingOptions: []
        )
        defer { generalWindow.orderOut(nil) }
        let generalButtons = buttonBoundsFrames(in: generalWindow.contentView)
        XCTAssertFalse(generalButtons.isEmpty)
        for frame in generalButtons {
            XCTAssertLessThanOrEqual(frame.maxX, 580)
        }

        // 3. MainView stacked banners keep Filter by key pinned when recording starts
        store.backgroundError = PresentableError(title: "Sync Error", message: "Background sync failed")
        store.needsLogout = true
        store.customHotkeysPaused = true
        store.recordImportedGuardedHotkeys([hk2.id])
        store.lastImportSummary = ImportSummary(
            sourceName: "test.json",
            appliedCount: 1,
            disabledByGuardIDs: [hk2.id],
            skippedMessages: ["Warning 1"]
        )
        store.lastImportWarnings = ["Warning 1", "Warning 2"]
        let ui = UIState()
        let filterSession = RecorderSession()
        let (mainWindow, _) = hostInWindow(
            MainView(filterRecorderSession: filterSession)
                .environment(store)
                .environment(ui),
            size: NSSize(width: 1080, height: 620)
        )
        defer { mainWindow.orderOut(nil) }

        let filterInitialFrame = try omniboxKeyFilterFrame(in: mainWindow.contentView)
        filterSession.start(store: store, interpreter: KeyEventInterpreter(requireModifier: false)) { _ in }
        pumpRunLoop()
        let filterRecordingFrame = try omniboxKeyFilterFrame(in: mainWindow.contentView)
        XCTAssertEqual(filterRecordingFrame.minX, filterInitialFrame.minX, accuracy: 0.5)
        XCTAssertEqual(filterRecordingFrame.minY, filterInitialFrame.minY, accuracy: 0.5)
        XCTAssertEqual(filterRecordingFrame.width, filterInitialFrame.width, accuracy: 0.5)
        filterSession.stop(store: store)
        pumpRunLoop()
    }

    func testGuardedImportProfileSheetAtMinBoundsFitsFooter() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutGuardedImport")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        let safeDoc = tempDir.appendingPathComponent("notes.txt")
        try Data("hello\n".utf8).write(to: safeDoc)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: safeDoc.path)

        let existing = CustomHotkey(
            name: "Existing",
            combo: nil,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
        )
        try store.addCustomHotkey(existing)

        let guardedProfile = ShortcutProfile(custom: [
            CustomHotkey(name: "Blocked", combo: nil, action: HotkeyAction(kind: .openURL, value: "/tmp/evil.sh")),
            CustomHotkey(id: existing.id, name: "Multi Script", combo: KeyCombo(keyCode: UInt16(kVK_ANSI_D), modifiers: [.control, .option, .command]), action: HotkeyAction(kind: .shellScript, value: "echo 1\necho 2")),
            CustomHotkey(name: "Local Notes", combo: nil, action: HotkeyAction(kind: .openURL, value: safeDoc.path))
        ])
        let profileURL = tempDir.appendingPathComponent("guarded-profile.json")
        try ProfileCodec.encode(guardedProfile).write(to: profileURL)

        let (importWindow, _) = hostInWindow(
            ImportProfileSheet(fileURL: profileURL)
                .environment(store),
            size: NSSize(width: 660, height: 480)
        )
        defer { importWindow.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(200))
        pumpRunLoop()

        XCTAssertLessThanOrEqual(importWindow.minSize.width, 660)
        XCTAssertLessThanOrEqual(importWindow.minSize.height, 480)
        let footerFocusRings = focusRingFrames(in: importWindow.contentView)
            .filter { $0.minY >= 400 }
            .sorted { $0.minX < $1.minX }
        XCTAssertEqual(footerFocusRings.count, 2, "Guarded ImportProfileSheet must render both Cancel and Apply Import inside 660x480")
        for frame in footerFocusRings {
            XCTAssertLessThanOrEqual(frame.maxY, 480)
            XCTAssertLessThanOrEqual(frame.maxX, 660)
        }
    }

    // MARK: - UX3 Phase 1 Form Inputs, Calm Blank Sheet & Resizable Script Sheet Tests

    private func accessibilityTextValues(in window: NSWindow) -> [(text: String, frame: NSRect)] {
        let markerTitle = window.title.isEmpty ? "TestAXWindow-\(UUID().uuidString)" : window.title
        if window.title.isEmpty {
            window.title = markerTitle
        }

        let appAX = AXUIElementCreateApplication(getpid())
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appAX, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let axWindows = windowsRef as? [AXUIElement] else {
            return []
        }

        let targetAXWindow = axWindows.first { axWin in
            var titleRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axWin, kAXTitleAttribute as CFString, &titleRef) == .success else { return false }
            return (titleRef as? String) == markerTitle
        }
        guard let targetAXWindow else { return [] }

        let screenMaxY = NSScreen.screens.first?.frame.maxY ?? NSScreen.main?.frame.maxY ?? 0
        var results: [(String, NSRect)] = []

        func axFrame(of el: AXUIElement) -> NSRect {
            var posRef: CFTypeRef?
            var sizeRef: CFTypeRef?
            var pos = CGPoint.zero
            var size = CGSize.zero
            if AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &posRef) == .success,
               let posVal = posRef,
               CFGetTypeID(posVal) == AXValueGetTypeID() {
                AXValueGetValue(posVal as! AXValue, .cgPoint, &pos)
            }
            if AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sizeRef) == .success,
               let sizeVal = sizeRef,
               CFGetTypeID(sizeVal) == AXValueGetTypeID() {
                AXValueGetValue(sizeVal as! AXValue, .cgSize, &size)
            }
            // Convert Quartz top-left screen coordinates to AppKit bottom-left screen coordinates.
            let cocoaY = screenMaxY - pos.y - size.height
            return NSRect(x: pos.x, y: cocoaY, width: size.width, height: size.height)
        }

        func walk(_ el: AXUIElement) {
            let frame = axFrame(of: el)
            for attr in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
                var valRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(el, attr as CFString, &valRef) == .success,
                   let text = valRef as? String,
                   !text.isEmpty {
                    results.append((text, frame))
                }
            }
            var childrenRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenRef) == .success,
               let children = childrenRef as? [AXUIElement] {
                for child in children {
                    walk(child)
                }
            }
        }

        walk(targetAXWindow)
        return results
    }

    private func horizontalDividerFrames(in root: NSView?) -> [NSRect] {
        guard let root else { return [] }
        return allSubviews(in: root)
            .filter { view in
                guard isEffectivelyVisible(view) else { return false }
                if let box = view as? NSBox, box.boxType == .separator {
                    return box.frame.width >= 100 && box.frame.height <= 4
                }
                return view.frame.width >= 120 && view.frame.height > 0 && view.frame.height <= 2.5
            }
            .map { $0.convert($0.bounds, to: root) }
    }

    func testURLOrPathAndMenuTitleInputsAreFullWidth() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutFullWidthInputs")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        // 1. CustomHotkeyFormFields (.openURL) Name & URL or Path text fields >= 200pt
        let urlHotkey = CustomHotkey(
            name: "Docs",
            combo: nil,
            action: HotkeyAction(kind: .openURL, value: "https://example.com/some/very/long/path")
        )
        let (urlWindow, _) = hostInWindow(
            CustomHotkeyFormFields(
                hotkey: .constant(urlHotkey),
                excludingEntryID: nil,
                shortcutsList: []
            )
            .environment(store),
            size: NSSize(width: 520, height: 420),
            sizingOptions: []
        )
        defer { urlWindow.orderOut(nil) }

        let editableCustomFields = allSubviews(in: urlWindow.contentView)
            .compactMap { $0 as? NSTextField }
            .filter { $0.isEditable && isEffectivelyVisible($0) }
        XCTAssertGreaterThanOrEqual(editableCustomFields.count, 2, "Expected Name and URL or Path NSTextFields")
        let urlField = try XCTUnwrap(
            editableCustomFields.first(where: { $0.stringValue == urlHotkey.action.value }),
            "Expected URL or Path NSTextField"
        )
        let urlFrame = urlField.convert(urlField.bounds, to: urlWindow.contentView)
        XCTAssertGreaterThanOrEqual(urlFrame.width, 200, "URL or Path text field must be full-width (>= 200pt), got \(urlFrame.width)")

        // 2. AppMenuShortcutFormFields Menu Title text field >= 200pt even at 480pt sheet min width
        let (menuWindow, _) = hostInWindow(
            AppMenuShortcutFormFields(
                domain: .constant(PreferenceDomains.global),
                menuTitle: .constant("Export as PDF…"),
                useFullPath: .constant(false),
                combo: .constant(nil),
                excludingEntryID: nil,
                onPickFromRunningApp: {}
            )
            .environment(store),
            size: NSSize(width: 480, height: 360),
            sizingOptions: []
        )
        defer { menuWindow.orderOut(nil) }

        let menuFields = allSubviews(in: menuWindow.contentView)
            .compactMap { $0 as? NSTextField }
            .filter { $0.isEditable && isEffectivelyVisible($0) }
        let menuTitleField = try XCTUnwrap(
            menuFields.first(where: { $0.stringValue == "Export as PDF…" }),
            "Expected Menu Title NSTextField"
        )
        let menuTitleFrame = menuTitleField.convert(menuTitleField.bounds, to: menuWindow.contentView)
        XCTAssertGreaterThanOrEqual(menuTitleFrame.width, 200, "Menu Title text field must be full-width (>= 200pt), got \(menuTitleFrame.width)")
    }

    @MainActor
    @Observable
    fileprivate final class DraftHotkeyTestModel {
        var hotkey = CustomHotkey(
            name: "Test",
            combo: nil,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
        )
    }

    private struct DraftHotkeyTestView: View {
        @Bindable var model: DraftHotkeyTestModel
        let store: ShortcutStore
        let session: RecorderSession
        var isCreationMode: Bool

        var body: some View {
            CustomHotkeyFormFields(
                hotkey: $model.hotkey,
                excludingEntryID: nil,
                shortcutsList: [],
                isCreationMode: isCreationMode,
                recorderSession: session
            )
            .environment(store)
        }
    }

    func testCalmBlankCreationSheetNoWarningDividerAndRecorderStabilityOnClear() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutCalmAndClear")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        // 1. Calm blank NewCustomHotkeySheet initial state shows no empty-combo orange warning
        let (blankWindow, _) = hostInWindow(
            NewCustomHotkeySheet()
                .environment(store)
                .environment(UIState()),
            size: NSSize(width: 560, height: 420),
            styleMask: [.titled, .closable],
            sizingOptions: []
        )
        defer { blankWindow.orderOut(nil) }

        let blankTexts = accessibilityTextValues(in: blankWindow).map(\.text)
        XCTAssertTrue(
            blankTexts.contains(where: { $0.contains("Key Combination") }),
            "Expected AX tree to inspect blank NewCustomHotkeySheet labels; saw \(blankTexts)"
        )
        XCTAssertFalse(
            blankTexts.contains(where: { $0.contains("Key Combination is empty") || $0.contains("won't trigger globally") }),
            "Blank NewCustomHotkeySheet must not show empty-combo warning on initial open; saw \(blankTexts)"
        )

        // 2. Key Combination row has NO divider between recorder and warning, and recorderButtonFrame stays pinned when combo is set -> cleared
        let model = DraftHotkeyTestModel()
        let session = RecorderSession()

        let (formWindow, _) = hostInWindow(
            DraftHotkeyTestView(model: model, store: store, session: session, isCreationMode: true),
            size: NSSize(width: 520, height: 420),
            sizingOptions: []
        )
        defer { formWindow.orderOut(nil) }

        let initialRecorderFrame = try recorderButtonFrame(in: formWindow.contentView)

        // Set combo -> clear button appears at leading edge, recorder button stays pinned (minX/minY within 0.5pt)
        let testCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .option])
        model.hotkey.combo = testCombo
        pumpRunLoop()
        let withComboRecorderFrame = try recorderButtonFrame(in: formWindow.contentView)
        XCTAssertEqual(withComboRecorderFrame.minX, initialRecorderFrame.minX, accuracy: 0.5)
        XCTAssertEqual(withComboRecorderFrame.minY, initialRecorderFrame.minY, accuracy: 0.5)
        XCTAssertEqual(withComboRecorderFrame.width, initialRecorderFrame.width, accuracy: 0.5)

        // Clear combo back to nil -> clear button disappears AND empty-combo warning appears below in the same row
        model.hotkey.combo = nil
        pumpRunLoop()
        let clearedRecorderFrame = try recorderButtonFrame(in: formWindow.contentView)
        XCTAssertEqual(clearedRecorderFrame.minX, initialRecorderFrame.minX, accuracy: 0.5)
        XCTAssertEqual(clearedRecorderFrame.minY, initialRecorderFrame.minY, accuracy: 0.5)
        XCTAssertEqual(clearedRecorderFrame.width, initialRecorderFrame.width, accuracy: 0.5)

        // Verify empty-combo warning appeared after clearing and has NO divider separating it from Key Combination control
        let clearedTexts = accessibilityTextValues(in: formWindow)
        let emptyComboMatch = try XCTUnwrap(
            clearedTexts.first(where: { $0.text.contains("Key Combination is empty") }),
            "Expected empty-combo warning after clearing shortcut in creation form; saw \(clearedTexts.map(\.text))"
        )
        let contentView = try XCTUnwrap(formWindow.contentView)
        let emptyWarningInContent = contentView.convert(formWindow.convertFromScreen(emptyComboMatch.frame), from: nil)
        let emptyDividersBetween = horizontalDividerFrames(in: contentView).filter { div in
            div.midY > clearedRecorderFrame.maxY && div.midY < emptyWarningInContent.minY
        }
        XCTAssertTrue(
            emptyDividersBetween.isEmpty,
            "Expected zero divider lines between Key Combination control and empty-combo warning, found \(emptyDividersBetween)"
        )

        // Trigger validation warning inside Key Combination row and verify NO divider sits between recorder and warning
        let strictInterpreter = KeyEventInterpreter(requireModifier: true, allowFunctionModifier: false)
        session.start(store: store, interpreter: strictInterpreter) { _ in }
        _ = session.handleKeyInput(
            KeyEventInput(keyCode: UInt16(kVK_ANSI_A), modifiers: []),
            store: store,
            interpreter: strictInterpreter,
            beep: {},
            onCommit: { _ in }
        )
        pumpRunLoop()
        defer { session.stop(store: store) }

        let validationTexts = accessibilityTextValues(in: formWindow)
        let validationMatch = try XCTUnwrap(
            validationTexts.first(where: { $0.text.contains("Include at least") }),
            "Expected validation warning in Key Combination row"
        )
        let windowWarningFrame = formWindow.convertFromScreen(validationMatch.frame)
        let warningInContent = contentView.convert(windowWarningFrame, from: nil)
        let dividersBetween = horizontalDividerFrames(in: contentView).filter { div in
            div.midY > clearedRecorderFrame.maxY && div.midY < warningInContent.minY
        }
        XCTAssertTrue(
            dividersBetween.isEmpty,
            "Expected zero divider lines between Key Combination control and its attached warning, found \(dividersBetween)"
        )
    }

    @MainActor
    @Observable
    fileprivate final class ConfiguratorTestModeModel {
        var mode = "compact"
        var minSize: NSSize {
            switch mode {
            case "script": NSSize(width: 600, height: 580)
            case "expanded": NSSize(width: 640, height: 560)
            default: NSSize(width: 520, height: 380)
            }
        }
        var idealSize: NSSize {
            switch mode {
            case "script": NSSize(width: 660, height: 620)
            case "expanded": NSSize(width: 740, height: 660)
            default: NSSize(width: 560, height: 420)
            }
        }
    }

    private struct ConfiguratorTestView: View {
        let model: ConfiguratorTestModeModel
        var body: some View {
            Color.clear
                .frame(minWidth: model.minSize.width, idealWidth: model.idealSize.width, maxWidth: .infinity,
                       minHeight: model.minSize.height, idealHeight: model.idealSize.height, maxHeight: .infinity)
                .background(SheetWindowConfigurator(minSize: model.minSize, idealSize: model.idealSize, layoutKey: model.mode))
        }
    }

    func testNewCustomHotkeySheetResizabilityAutoExpandAndExpandedEditor() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutResizableScriptSheet")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()

        // 1. Compact NewCustomHotkeySheet and NewAppMenuShortcutSheet gain .resizable on their NSWindow
        let (compactWindow, _) = hostInWindow(
            NewCustomHotkeySheet()
                .environment(store)
                .environment(UIState()),
            size: NSSize(width: 560, height: 420),
            styleMask: [.titled, .closable],
            sizingOptions: []
        )
        defer { compactWindow.orderOut(nil) }
        XCTAssertTrue(compactWindow.styleMask.contains(.resizable), "NewCustomHotkeySheet window must become .resizable")

        let (menuSheetWindow, _) = hostInWindow(
            NewAppMenuShortcutSheet(initialDomain: nil)
                .environment(store)
                .environment(UIState()),
            size: NSSize(width: 540, height: 420),
            styleMask: [.titled, .closable],
            sizingOptions: []
        )
        defer { menuSheetWindow.orderOut(nil) }
        XCTAssertTrue(menuSheetWindow.styleMask.contains(.resizable), "NewAppMenuShortcutSheet window must become .resizable")

        // 2. NewCustomHotkeySheet with .shellScript and .appleScript auto-expands height >= 560 with MonospacedScriptEditor visible & unclipped
        for kind in [HotkeyAction.Kind.shellScript, HotkeyAction.Kind.appleScript] {
            let scriptDraft = CustomHotkey(
                name: "Auto Expand \(kind.rawValue)",
                combo: nil,
                action: HotkeyAction(kind: kind, value: "echo line1\necho line2")
            )
            let (scriptWindow, _) = hostInWindow(
                NewCustomHotkeySheet(initialDraft: scriptDraft)
                    .environment(store)
                    .environment(UIState()),
                size: NSSize(width: 560, height: 420),
                styleMask: [.titled, .closable],
                sizingOptions: []
            )
            defer { scriptWindow.orderOut(nil) }
            pumpRunLoop(seconds: 0.35)

            let scriptContentSize = scriptWindow.contentRect(forFrameRect: scriptWindow.frame).size
            XCTAssertGreaterThanOrEqual(scriptContentSize.height, 560, "\(kind.rawValue) mode should auto-expand sheet height >= 560pt, got \(scriptContentSize.height)")
            XCTAssertGreaterThanOrEqual(scriptContentSize.width, 600, "\(kind.rawValue) mode should auto-expand sheet width >= 600pt, got \(scriptContentSize.width)")

            let scriptTextView = try XCTUnwrap(
                allSubviews(in: scriptWindow.contentView)
                    .compactMap { $0 as? NSTextView }
                    .first(where: { $0.isEditable && isEffectivelyVisible($0) }),
                "Expected visible MonospacedScriptEditor NSTextView for \(kind.rawValue)"
            )
            let scriptScroll = try XCTUnwrap(scriptTextView.enclosingScrollView)
            let scriptFrame = scriptScroll.convert(scriptScroll.bounds, to: scriptWindow.contentView)
            XCTAssertGreaterThanOrEqual(scriptFrame.height, 150, "MonospacedScriptEditor must not clip below 150pt for \(kind.rawValue)")
            XCTAssertLessThanOrEqual(scriptFrame.maxY, scriptContentSize.height)
        }

        // 3. SheetWindowConfigurator transitions cleanly across compact -> script -> expanded -> compact
        let modeModel = ConfiguratorTestModeModel()
        let (transitionWindow, _) = hostInWindow(
            ConfiguratorTestView(model: modeModel),
            size: NSSize(width: 560, height: 420),
            styleMask: [.titled, .closable],
            sizingOptions: []
        )
        defer { transitionWindow.orderOut(nil) }
        XCTAssertTrue(transitionWindow.styleMask.contains(.resizable))

        modeModel.mode = "script"
        pumpRunLoop(seconds: 0.4)
        let afterScript = transitionWindow.contentRect(forFrameRect: transitionWindow.frame).size
        XCTAssertGreaterThanOrEqual(afterScript.height, 580)
        XCTAssertGreaterThanOrEqual(afterScript.width, 660)

        modeModel.mode = "expanded"
        pumpRunLoop(seconds: 0.4)
        let afterExpanded = transitionWindow.contentRect(forFrameRect: transitionWindow.frame).size
        XCTAssertGreaterThanOrEqual(afterExpanded.height, 640)
        XCTAssertGreaterThanOrEqual(afterExpanded.width, 740)

        modeModel.mode = "compact"
        pumpRunLoop(seconds: 0.4)
        let afterContract = transitionWindow.contentRect(forFrameRect: transitionWindow.frame).size
        XCTAssertLessThan(afterContract.height, 460)
        XCTAssertLessThan(afterContract.width, 600)

        // If user manually drags larger, returning from script/expanded to compact preserves user size
        transitionWindow.setContentSize(NSSize(width: 820, height: 720))
        NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: transitionWindow)
        modeModel.mode = "script"
        pumpRunLoop(seconds: 0.4)
        modeModel.mode = "compact"
        pumpRunLoop(seconds: 0.4)
        let afterUserDragReturn = transitionWindow.contentRect(forFrameRect: transitionWindow.frame).size
        XCTAssertGreaterThanOrEqual(afterUserDragReturn.width, 815)
        XCTAssertGreaterThanOrEqual(afterUserDragReturn.height, 715)

        // Offscreen (non-visible) window is never mutated by SheetWindowConfigurator
        let offscreenModel = ConfiguratorTestModeModel()
        let offscreenController = NSHostingController(rootView: ConfiguratorTestView(model: offscreenModel))
        offscreenController.sizingOptions = []
        let offscreenWindow = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 400, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        offscreenWindow.contentViewController = offscreenController
        offscreenWindow.layoutIfNeeded()
        pumpRunLoop(seconds: 0.2)
        XCTAssertFalse(offscreenWindow.isVisible)
        XCTAssertFalse(offscreenWindow.styleMask.contains(.resizable))

        // 4. Expanded Editor mode stretches MonospacedScriptEditor vertically and grows with sheet height
        let expandedDraft = CustomHotkey(
            name: "Expanded Script",
            combo: nil,
            action: HotkeyAction(kind: .appleScript, value: "beep")
        )
        let (expandedWindow, _) = hostInWindow(
            NewCustomHotkeySheet(initialDraft: expandedDraft, initialEditorExpanded: true)
                .environment(store)
                .environment(UIState()),
            size: NSSize(width: 740, height: 660),
            styleMask: [.titled, .closable],
            sizingOptions: []
        )
        defer { expandedWindow.orderOut(nil) }

        let expandedTextView = try XCTUnwrap(
            allSubviews(in: expandedWindow.contentView)
                .compactMap { $0 as? NSTextView }
                .first(where: { $0.isEditable && isEffectivelyVisible($0) }),
            "Expected MonospacedScriptEditor in expanded mode"
        )
        let expandedScroll = try XCTUnwrap(expandedTextView.enclosingScrollView)
        let expandedFrameBefore = expandedScroll.convert(expandedScroll.bounds, to: expandedWindow.contentView)
        XCTAssertGreaterThanOrEqual(expandedFrameBefore.height, 260)

        expandedWindow.setContentSize(NSSize(width: 820, height: 800))
        pumpRunLoop()
        let expandedFrameAfter = expandedScroll.convert(expandedScroll.bounds, to: expandedWindow.contentView)
        XCTAssertGreaterThan(
            expandedFrameAfter.height,
            expandedFrameBefore.height + 100,
            "MonospacedScriptEditor must expand vertically when user resizes the sheet taller"
        )
    }

    // MARK: - UX3 Phase 4 Option D Single-Row Omnibox & Toolbar Paused Pill Geometry Tests

    func testMainViewChainedFilterBarAtMinSizeHasNoClippingAndUnambiguousRecorder() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutPhase4Omnibox")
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

        let splitView = try XCTUnwrap(allSubviews(in: contentRoot).compactMap { $0 as? NSSplitView }.first)
        XCTAssertGreaterThanOrEqual(splitView.arrangedSubviews.count, 3)
        let contentPaneView = splitView.arrangedSubviews[1]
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

    // MARK: - UX3 Phase 3 Placeholder Dimming, Script Stretch & Settings Cohesion Tests

    private func assertDimmedPlainPlaceholder(_ field: NSTextField, expected: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let attributed = try XCTUnwrap(field.placeholderAttributedString, "Expected placeholderAttributedString", file: file, line: line)
        XCTAssertEqual(attributed.string, expected, file: file, line: line)
        let fullRange = NSRange(location: 0, length: attributed.length)
        attributed.enumerateAttributes(in: fullRange) { attrs, _, _ in
            XCTAssertNil(attrs[.link], "Placeholder text must not carry link styling", file: file, line: line)
            XCTAssertEqual(
                attrs[.foregroundColor] as? NSColor,
                NSColor.placeholderTextColor,
                "Placeholder text must use NSColor.placeholderTextColor",
                file: file,
                line: line
            )
        }
    }

    func testUX3Phase3PlaceholderDimmingScriptStretchAndSettingsCohesion() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutPhase3Cohesion")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(in: tempDir.url, backend: InMemoryPreferencesBackend.seededBaseline())
        await store.reloadAll()
        try await store.createBackup(reason: "Phase 3 Settings Cohesion")

        // 1. URL or Path and Menu Title placeholders use dimmed placeholderTextColor with zero blue link attributes
        let blankURLHotkey = CustomHotkey(
            name: "",
            combo: nil,
            action: HotkeyAction(kind: .openURL, value: "")
        )
        let (urlPlaceholderWindow, _) = hostInWindow(
            CustomHotkeyFormFields(
                hotkey: .constant(blankURLHotkey),
                excludingEntryID: nil,
                shortcutsList: []
            )
            .environment(store),
            size: NSSize(width: 520, height: 420),
            sizingOptions: []
        )
        defer { urlPlaceholderWindow.orderOut(nil) }

        let urlField = try XCTUnwrap(
            allSubviews(in: urlPlaceholderWindow.contentView)
                .compactMap { $0 as? NSTextField }
                .first(where: { $0.isEditable && $0.accessibilityLabel() == "URL or Path" })
        )
        try assertDimmedPlainPlaceholder(urlField, expected: "https://example.com or ~/Documents/Notes.pdf")

        let (menuPlaceholderWindow, _) = hostInWindow(
            AppMenuShortcutFormFields(
                domain: .constant(PreferenceDomains.global),
                menuTitle: .constant(""),
                useFullPath: .constant(false),
                combo: .constant(nil),
                excludingEntryID: nil,
                onPickFromRunningApp: {}
            )
            .environment(store),
            size: NSSize(width: 480, height: 360),
            sizingOptions: []
        )
        defer { menuPlaceholderWindow.orderOut(nil) }

        let menuField = try XCTUnwrap(
            allSubviews(in: menuPlaceholderWindow.contentView)
                .compactMap { $0 as? NSTextField }
                .first(where: { $0.isEditable && $0.accessibilityLabel() == "Menu Title" })
        )
        try assertDimmedPlainPlaceholder(menuField, expected: "Exact menu item title")

        // 2. Inline script editor in NewCustomHotkeySheet stretches to footer at default size and grows on resize (zero dead whitespace)
        for kind in [HotkeyAction.Kind.shellScript, HotkeyAction.Kind.appleScript] {
            let scriptDraft = CustomHotkey(
                name: "Stretch \(kind.rawValue)",
                combo: nil,
                action: HotkeyAction(kind: kind, value: "echo stretch")
            )
            let (scriptWindow, _) = hostInWindow(
                NewCustomHotkeySheet(initialDraft: scriptDraft)
                    .environment(store)
                    .environment(UIState()),
                size: NSSize(width: 560, height: 420),
                styleMask: [.titled, .closable],
                sizingOptions: []
            )
            defer { scriptWindow.orderOut(nil) }
            pumpRunLoop(seconds: 0.35)

            let scriptTextView = try XCTUnwrap(
                allSubviews(in: scriptWindow.contentView)
                    .compactMap { $0 as? NSTextView }
                    .first(where: { $0.isEditable && isEffectivelyVisible($0) })
            )
            let scriptScroll = try XCTUnwrap(scriptTextView.enclosingScrollView)
            let scrollFrameBefore = scriptScroll.convert(scriptScroll.bounds, to: scriptWindow.contentView)
            let createButtonBefore = try XCTUnwrap(buttonBoundsFrames(in: scriptWindow.contentView).max(by: { $0.minY < $1.minY }))
            let gapBefore = createButtonBefore.minY - scrollFrameBefore.maxY
            XCTAssertGreaterThanOrEqual(scrollFrameBefore.height, 200, "Script editor should stretch vertically to fill card space for \(kind.rawValue)")
            XCTAssertLessThanOrEqual(gapBefore, 75, "Dead whitespace below script editor (\(gapBefore)pt) should not exceed card/footer chrome for \(kind.rawValue)")

            scriptWindow.setContentSize(NSSize(width: 760, height: 780))
            pumpRunLoop(seconds: 0.25)
            let scrollFrameAfter = scriptScroll.convert(scriptScroll.bounds, to: scriptWindow.contentView)
            let createButtonAfter = try XCTUnwrap(buttonBoundsFrames(in: scriptWindow.contentView).max(by: { $0.minY < $1.minY }))
            let gapAfter = createButtonAfter.minY - scrollFrameAfter.maxY
            XCTAssertGreaterThanOrEqual(scrollFrameAfter.height, scrollFrameBefore.height + 120, "Script editor must stretch when resizing \(kind.rawValue) sheet taller")
            XCTAssertLessThanOrEqual(gapAfter, 75, "Dead whitespace must stay compact (\(gapAfter)pt) after resizing \(kind.rawValue) sheet taller")
        }

        // 3. All 5 Settings tabs use cohesive 20pt-inset full-width geometry (no narrow .formStyle(.grouped) centering)
        let settingsTabs: [(name: String, expectTrailingControl: Bool, view: AnyView)] = [
            ("General", true, AnyView(GeneralSettingsTab().environment(store))),
            ("Cheat Sheet", true, AnyView(CheatSheetSettingsTab())),
            ("Permissions", true, AnyView(PermissionsSettingsTab())),
            ("Profiles", false, AnyView(ProfilesSettingsTab(presentedSheet: .constant(nil)).environment(store).environment(UIState()))),
            ("Backups", true, AnyView(BackupsSettingsTab(presentedError: .constant(nil)).environment(store)))
        ]

        for tab in settingsTabs {
            let (tabWindow, _) = hostInWindow(
                tab.view,
                size: NSSize(width: 580, height: 480),
                sizingOptions: []
            )
            defer { tabWindow.orderOut(nil) }

            let contentView = try XCTUnwrap(tabWindow.contentView)
            let rawAXTexts = accessibilityTextValues(in: tabWindow)
            var axTextFrames: [NSRect] = []
            for item in rawAXTexts where !item.text.hasPrefix("TestAXWindow-") {
                let converted = contentView.convert(tabWindow.convertFromScreen(item.frame), from: nil)
                if converted.width > 4 && converted.width < 570 && converted.height > 4 && converted.height < 120 {
                    axTextFrames.append(converted)
                }
            }
            var rawControls: [NSRect] = []
            for view in allSubviews(in: contentView) {
                guard let control = view as? NSControl,
                      !(control is NSScroller),
                      isEffectivelyVisible(control),
                      control.frame.width > 10 else { continue }
                rawControls.append(control.convert(control.bounds, to: contentView))
            }
            let buttonFrames: [NSRect] = buttonBoundsFrames(in: contentView)
            let interactiveFrames: [NSRect] = (rawControls + buttonFrames).filter {
                $0.width > 0 && $0.width < 570 && $0.height > 0
            }
            let combinedFrames: [NSRect] = axTextFrames + interactiveFrames
            let minContentX = try XCTUnwrap(combinedFrames.map(\.minX).min(), "Expected content frames in \(tab.name) tab")
            XCTAssertGreaterThanOrEqual(minContentX, 16)
            XCTAssertLessThanOrEqual(
                minContentX,
                45,
                "\(tab.name) tab must align cleanly near 20pt left margin at 580pt width (got minX \(minContentX))"
            )

            if tab.expectTrailingControl {
                let maxControlX = try XCTUnwrap(interactiveFrames.map(\.maxX).max(), "Expected trailing controls in \(tab.name) tab")
                XCTAssertGreaterThanOrEqual(
                    maxControlX,
                    510,
                    "\(tab.name) tab controls must span full width near 560pt at 580pt width (got maxX \(maxControlX))"
                )
                XCTAssertLessThanOrEqual(maxControlX, 565)
            }

            if tab.name == "General" {
                let switchCount = allSubviews(in: contentView)
                    .compactMap { $0 as? NSSwitch }
                    .filter { isEffectivelyVisible($0) }
                    .count
                XCTAssertEqual(switchCount, 4, "GeneralSettingsTab must expose 4 native NSSwitch controls")
            }
        }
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

    func testOptionBOmniboxZeroShiftAndPopoverScrollViewStability() async throws {
        let tempDir = try TemporaryDirectory(prefix: "UILayoutOptionBOmniboxPopover")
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
