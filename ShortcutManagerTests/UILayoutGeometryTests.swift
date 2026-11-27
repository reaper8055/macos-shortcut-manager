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
            size: NSSize(width: 660, height: 480)
        )
        defer { window.orderOut(nil) }

        XCTAssertGreaterThanOrEqual(window.minSize.width, 660)
        XCTAssertGreaterThanOrEqual(window.minSize.height, 480)

        let titlebarAndContentViews = allSubviews(in: window.contentView?.superview)
        let visibleClippedIndicators = titlebarAndContentViews.filter {
            String(describing: type(of: $0)).contains("ClippedItemsIndicator") && isEffectivelyVisible($0)
        }
        XCTAssertTrue(
            visibleClippedIndicators.isEmpty,
            "SettingsView must not show >> toolbar overflow indicator at min width"
        )

        if let tabControl = titlebarAndContentViews.compactMap({ $0 as? NSSegmentedControl }).first {
            XCTAssertEqual(tabControl.segmentCount, 5)
            XCTAssertLessThanOrEqual(tabControl.frame.width, 660)
            XCTAssertGreaterThanOrEqual(tabControl.frame.width + 1, tabControl.fittingSize.width)
        }

        let (backupsWindow, _) = hostInWindow(
            BackupsSettingsTab(presentedError: .constant(nil))
                .environment(store),
            size: NSSize(width: 660, height: 480),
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
        XCTAssertLessThanOrEqual(snapshotFrame.maxX, 660)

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
            XCTAssertLessThanOrEqual(footerButtons[1].maxX, 660)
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

        // 2. GeneralSettingsTab renders cleanly at 660x480 without horizontal overflow
        let (generalWindow, _) = hostInWindow(
            GeneralSettingsTab(),
            size: NSSize(width: 660, height: 480),
            sizingOptions: []
        )
        defer { generalWindow.orderOut(nil) }
        let generalButtons = buttonBoundsFrames(in: generalWindow.contentView)
        XCTAssertFalse(generalButtons.isEmpty)
        for frame in generalButtons {
            XCTAssertLessThanOrEqual(frame.maxX, 660)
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

        let filterInitialFrame = try recorderButtonFrame(in: mainWindow.contentView)
        filterSession.start(store: store, interpreter: KeyEventInterpreter(requireModifier: false)) { _ in }
        pumpRunLoop()
        let filterRecordingFrame = try recorderButtonFrame(in: mainWindow.contentView)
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
}
