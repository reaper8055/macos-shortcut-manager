import AppKit
import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

@MainActor
final class MenuBarControllerTests: XCTestCase {
    private var tempDir: TemporaryDirectory!
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        tempDir = try TemporaryDirectory(prefix: "MenuBarControllerTests")
        suiteName = "MenuBarControllerTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() async throws {
        if let suiteName {
            defaults?.removePersistentDomain(forName: suiteName)
        }
        defaults = nil
        suiteName = nil
        tempDir?.cleanup()
        tempDir = nil
    }

    func testConfigurationConstantsAndDefaultsHelpers() {
        XCTAssertEqual(MenuBarController.statusButtonSendActionMask, [.leftMouseDown, .rightMouseDown])
        XCTAssertEqual(MenuBarController.popoverBehavior, .applicationDefined)
        XCTAssertEqual(MenuBarController.hostingSizingOptions, [.preferredContentSize])

        XCTAssertTrue(MenuBarController.resolvedShowMenuBarIcon(in: defaults))
        defaults.set(false, forKey: AppSettingsKey.showMenuBarIcon)
        XCTAssertFalse(MenuBarController.resolvedShowMenuBarIcon(in: defaults))
        defaults.set(true, forKey: AppSettingsKey.showMenuBarIcon)
        XCTAssertTrue(MenuBarController.resolvedShowMenuBarIcon(in: defaults))

        for variant in AppIconVariant.allCases {
            let image = MenuBarController.menuBarImage(for: variant)
            XCTAssertTrue(image.isTemplate)
            XCTAssertGreaterThan(image.size.width, 0)
            XCTAssertGreaterThan(image.size.height, 0)
        }
    }

    func testDismissPredicatesPreventDoubleToggleAndHonorPopoverBounds() {
        let statusWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 32, height: 24),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let popoverWindow = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 360, height: 220),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let childWindow = NSWindow(
            contentRect: NSRect(x: 120, y: 120, width: 100, height: 80),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        popoverWindow.addChildWindow(childWindow, ordered: .above)
        let otherWindow = NSWindow(
            contentRect: NSRect(x: 300, y: 300, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        defer {
            popoverWindow.removeChildWindow(childWindow)
            statusWindow.orderOut(nil)
            popoverWindow.orderOut(nil)
            childWindow.orderOut(nil)
            otherWindow.orderOut(nil)
        }

        let buttonBounds = NSRect(x: 0, y: 0, width: 28, height: 22)

        // Clicking inside status bar button does NOT dismiss in local monitor (action handles toggle)
        XCTAssertFalse(MenuBarController.shouldDismissOnLocalMouseDown(
            eventWindow: statusWindow,
            popoverWindow: popoverWindow,
            statusButtonWindow: statusWindow,
            pointInStatusButton: NSPoint(x: 14, y: 10),
            statusButtonBounds: buttonBounds
        ))

        // Clicking inside popover or its child window does NOT dismiss
        XCTAssertFalse(MenuBarController.shouldDismissOnLocalMouseDown(
            eventWindow: popoverWindow,
            popoverWindow: popoverWindow,
            statusButtonWindow: statusWindow,
            pointInStatusButton: nil,
            statusButtonBounds: buttonBounds
        ))
        XCTAssertFalse(MenuBarController.shouldDismissOnLocalMouseDown(
            eventWindow: childWindow,
            popoverWindow: popoverWindow,
            statusButtonWindow: statusWindow,
            pointInStatusButton: nil,
            statusButtonBounds: buttonBounds
        ))

        // Clicking another window or outside button bounds DOES dismiss
        XCTAssertTrue(MenuBarController.shouldDismissOnLocalMouseDown(
            eventWindow: otherWindow,
            popoverWindow: popoverWindow,
            statusButtonWindow: statusWindow,
            pointInStatusButton: nil,
            statusButtonBounds: buttonBounds
        ))
        XCTAssertTrue(MenuBarController.shouldDismissOnLocalMouseDown(
            eventWindow: statusWindow,
            popoverWindow: popoverWindow,
            statusButtonWindow: statusWindow,
            pointInStatusButton: NSPoint(x: 80, y: 10),
            statusButtonBounds: buttonBounds
        ))

        // Escape key dismissal rules
        XCTAssertTrue(MenuBarController.shouldDismissOnKeyDown(
            keyCode: UInt16(kVK_Escape),
            modifierFlags: [],
            eventWindow: popoverWindow,
            popoverWindow: popoverWindow,
            keyWindow: popoverWindow
        ))
        XCTAssertTrue(MenuBarController.shouldDismissOnKeyDown(
            keyCode: UInt16(kVK_Escape),
            modifierFlags: [.capsLock, .function],
            eventWindow: nil,
            popoverWindow: popoverWindow,
            keyWindow: popoverWindow
        ))
        XCTAssertFalse(MenuBarController.shouldDismissOnKeyDown(
            keyCode: UInt16(kVK_Escape),
            modifierFlags: [.command],
            eventWindow: popoverWindow,
            popoverWindow: popoverWindow,
            keyWindow: popoverWindow
        ))
        XCTAssertFalse(MenuBarController.shouldDismissOnKeyDown(
            keyCode: UInt16(kVK_Return),
            modifierFlags: [],
            eventWindow: popoverWindow,
            popoverWindow: popoverWindow,
            keyWindow: popoverWindow
        ))
        XCTAssertFalse(MenuBarController.shouldDismissOnKeyDown(
            keyCode: UInt16(kVK_Escape),
            modifierFlags: [],
            eventWindow: otherWindow,
            popoverWindow: popoverWindow,
            keyWindow: otherWindow
        ))
    }

    func testControllerSyncsUserDefaultsVisibilityAndTeardownCleansStatusItem() {
        let store = ShortcutStore.makeTestStore(in: tempDir.url, userDefaults: defaults)
        let ui = UIState()
        let controller = MenuBarController(store: store, ui: ui, userDefaults: defaults)
        defer { controller.teardown() }

        XCTAssertTrue(controller.isStatusItemVisible)
        XCTAssertFalse(controller.isPopoverShown)

        defaults.set(false, forKey: AppSettingsKey.showMenuBarIcon)
        controller.applySettingsFromDefaults()
        XCTAssertFalse(controller.isStatusItemVisible)

        defaults.set(true, forKey: AppSettingsKey.showMenuBarIcon)
        defaults.set(AppIconVariant.optionB.rawValue, forKey: AppSettingsKey.iconVariant)
        controller.applySettingsFromDefaults()
        XCTAssertTrue(controller.isStatusItemVisible)

        controller.teardown()
        XCTAssertFalse(controller.isStatusItemVisible)
    }

    func testStatusButtonAppearsDisabledTracksCustomHotkeysPaused() async throws {
        let store = ShortcutStore.makeTestStore(in: tempDir.url, userDefaults: defaults)
        store.customHotkeysPaused = false
        let controller = MenuBarController(store: store, ui: UIState(), userDefaults: defaults)
        defer { controller.teardown() }

        XCTAssertFalse(controller.statusButtonAppearsDisabled)

        store.customHotkeysPaused = true
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(controller.statusButtonAppearsDisabled, "Paused hotkeys must dim the status item")

        store.customHotkeysPaused = false
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(controller.statusButtonAppearsDisabled, "Observation must re-arm after the first change")
    }
}
