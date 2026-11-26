import AppKit
import XCTest
@testable import ShortcutManager

@MainActor
final class CheatSheetControllerTests: XCTestCase {
    private var previousEnabled: Any?
    private var previousDuration: Any?

    override func setUp() async throws {
        let defaults = UserDefaults.standard
        previousEnabled = defaults.object(forKey: AppSettingsKey.cheatSheetEnabled)
        previousDuration = defaults.object(forKey: AppSettingsKey.cheatSheetHoldDuration)
    }

    override func tearDown() async throws {
        CheatSheetController.shared.dismiss()
        let defaults = UserDefaults.standard
        if let previousEnabled {
            defaults.set(previousEnabled, forKey: AppSettingsKey.cheatSheetEnabled)
        } else {
            defaults.removeObject(forKey: AppSettingsKey.cheatSheetEnabled)
        }
        if let previousDuration {
            defaults.set(previousDuration, forKey: AppSettingsKey.cheatSheetHoldDuration)
        } else {
            defaults.removeObject(forKey: AppSettingsKey.cheatSheetHoldDuration)
        }
    }

    func testNormalizedModifierFlagsStripsCapsLockAndDeviceBits() {
        let rawFlags: NSEvent.ModifierFlags = [.command, .capsLock, .numericPad, NSEvent.ModifierFlags(rawValue: 0x08)]
        XCTAssertEqual(CheatSheetController.normalizedModifierFlags(rawFlags), [.command, .numericPad])
        XCTAssertEqual(CheatSheetController.normalizedModifierFlags([.command, .capsLock]), .command)
    }

    func testCenteredPanelFrameCentersAndClampsToVisibleFrame() {
        let largeVisible = NSRect(x: 100, y: 50, width: 1400, height: 900)
        let centered = CheatSheetController.centeredPanelFrame(size: NSSize(width: 820, height: 520), in: largeVisible)
        XCTAssertEqual(centered, NSRect(x: 390, y: 240, width: 820, height: 520))

        let smallVisible = NSRect(x: 100, y: 50, width: 600, height: 400)
        let clamped = CheatSheetController.centeredPanelFrame(size: NSSize(width: 820, height: 520), in: smallVisible)
        XCTAssertEqual(clamped, smallVisible)
    }

    func testPreviewModeIgnoresFlagsChangedUntilDismissed() {
        let controller = CheatSheetController.shared
        controller.dismiss()
        XCTAssertFalse(controller.isShowing)
        XCTAssertFalse(controller.isPreviewMode)

        controller.showPreview()
        XCTAssertTrue(controller.isShowing)
        XCTAssertTrue(controller.isPreviewMode)

        controller.handleFlagsChanged([])
        controller.handleFlagsChanged([.option])
        XCTAssertTrue(controller.isShowing, "Flags changes must not dismiss preview mode")
        XCTAssertTrue(controller.isPreviewMode)

        controller.dismiss()
        XCTAssertFalse(controller.isShowing)
        XCTAssertFalse(controller.isPreviewMode)
    }

    func testDisabledOrReleasedCommandCancelsHoldTimer() {
        let defaults = UserDefaults.standard
        let controller = CheatSheetController.shared

        defaults.set(false, forKey: AppSettingsKey.cheatSheetEnabled)
        controller.handleFlagsChanged(.command)
        XCTAssertFalse(controller.isShowing)

        defaults.set(true, forKey: AppSettingsKey.cheatSheetEnabled)
        defaults.set(10.0, forKey: AppSettingsKey.cheatSheetHoldDuration)
        controller.handleFlagsChanged([.command, .capsLock])
        controller.handleFlagsChanged([.command, .option])
        controller.handleFlagsChanged([])
        XCTAssertFalse(controller.isShowing)
        XCTAssertFalse(controller.isPreviewMode)
    }
}
