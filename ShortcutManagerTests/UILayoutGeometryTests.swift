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
                name: "Custom Action \(index)",
                combo: KeyCombo(keyCode: UInt16(kVK_ANSI_A + index), modifiers: [.control, .option, .command]),
                action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
            ))
        }
        store.backgroundError = PresentableError(title: "Error", message: "Sample long background warning message that wraps cleanly.")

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
                containsExecutableScripts: true,
                hasMultiLineScripts: true,
                hasNonWebURLs: true,
                hasCollisions: true,
                hasSkippedItems: true,
                disableExecutableScripts: .constant(true)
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
}
