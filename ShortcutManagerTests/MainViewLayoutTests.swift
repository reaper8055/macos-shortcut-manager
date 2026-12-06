import AppKit
import Carbon.HIToolbox
import SwiftUI
import XCTest
@testable import ShortcutManager

/// MainView, detail pane and banner layout geometry.
@MainActor
final class MainViewLayoutTests: XCTestCase, UILayoutTestHarness {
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

        let entriesTable = try XCTUnwrap(entriesTableView(in: window.contentView))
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
}
