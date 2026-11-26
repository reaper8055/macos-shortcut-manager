import AppKit
import XCTest
@testable import ShortcutManager

@MainActor
final class CheatSheetControllerTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var controller: CheatSheetController!

    override func setUp() async throws {
        suiteName = "CheatSheetControllerTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        controller = CheatSheetController(userDefaults: defaults)
    }

    override func tearDown() async throws {
        controller?.dismiss()
        controller = nil
        if let suiteName {
            defaults?.removePersistentDomain(forName: suiteName)
        }
        defaults = nil
        suiteName = nil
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
        defaults.set(false, forKey: AppSettingsKey.cheatSheetEnabled)
        controller.handleFlagsChanged(.command)
        XCTAssertFalse(controller.isShowing)

        defaults.set(true, forKey: AppSettingsKey.cheatSheetEnabled)
        defaults.set(3.0, forKey: AppSettingsKey.cheatSheetHoldDuration)
        controller.handleFlagsChanged([.command, .capsLock])
        controller.handleFlagsChanged([.command, .option])
        controller.handleFlagsChanged([])
        XCTAssertFalse(controller.isShowing)
        XCTAssertFalse(controller.isPreviewMode)
    }

    func testHoldDurationClampingAndIconVariantFallback() {
        XCTAssertEqual(AppSettingsKey.clampedHoldDuration(from: .nan), 1.0)
        XCTAssertEqual(AppSettingsKey.clampedHoldDuration(from: .infinity), 1.0)
        XCTAssertEqual(AppSettingsKey.clampedHoldDuration(from: -.infinity), 1.0)
        XCTAssertEqual(AppSettingsKey.clampedHoldDuration(from: 0.0), 1.0)
        XCTAssertEqual(AppSettingsKey.clampedHoldDuration(from: -2.0), 1.0)
        XCTAssertEqual(AppSettingsKey.clampedHoldDuration(from: 0.1), 0.4)
        XCTAssertEqual(AppSettingsKey.clampedHoldDuration(from: 0.4), 0.4)
        XCTAssertEqual(AppSettingsKey.clampedHoldDuration(from: 1.8), 1.8)
        XCTAssertEqual(AppSettingsKey.clampedHoldDuration(from: 3.0), 3.0)
        XCTAssertEqual(AppSettingsKey.clampedHoldDuration(from: 10.0), 3.0)

        XCTAssertEqual(controller.holdDuration, 1.0)
        defaults.set(10.0, forKey: AppSettingsKey.cheatSheetHoldDuration)
        XCTAssertEqual(controller.holdDuration, 3.0)
        defaults.set(0.05, forKey: AppSettingsKey.cheatSheetHoldDuration)
        XCTAssertEqual(controller.holdDuration, 0.4)
        defaults.set(-1.0, forKey: AppSettingsKey.cheatSheetHoldDuration)
        XCTAssertEqual(controller.holdDuration, 1.0)
        defaults.set(Double.nan, forKey: AppSettingsKey.cheatSheetHoldDuration)
        XCTAssertEqual(controller.holdDuration, 1.0)
        defaults.set(Double.infinity, forKey: AppSettingsKey.cheatSheetHoldDuration)
        XCTAssertEqual(controller.holdDuration, 1.0)

        XCTAssertEqual(AppSettingsKey.iconVariant(in: defaults), .optionA)
        defaults.set("invalid", forKey: AppSettingsKey.iconVariant)
        XCTAssertEqual(AppSettingsKey.iconVariant(in: defaults), .optionA)
        defaults.set("B", forKey: AppSettingsKey.iconVariant)
        XCTAssertEqual(AppSettingsKey.iconVariant(in: defaults), .optionB)
        defaults.set("C", forKey: AppSettingsKey.iconVariant)
        XCTAssertEqual(AppSettingsKey.iconVariant(in: defaults), .optionC)
    }

    func testShouldDismissOnLocalMouseDownInsideVsOutsidePanelFrame() {
        let panelFrame = NSRect(x: 100, y: 100, width: 820, height: 520)

        // Clicking inside panel content or on its scrollbar edge must not dismiss.
        XCTAssertFalse(CheatSheetController.shouldDismissOnLocalMouseDown(
            screenPoint: NSPoint(x: 500, y: 300),
            panelFrame: panelFrame
        ))
        XCTAssertFalse(CheatSheetController.shouldDismissOnLocalMouseDown(
            screenPoint: NSPoint(x: 915, y: 300),
            panelFrame: panelFrame
        ))

        // Clicking outside panel frame or when panel frame is nil dismisses.
        XCTAssertTrue(CheatSheetController.shouldDismissOnLocalMouseDown(
            screenPoint: NSPoint(x: 50, y: 300),
            panelFrame: panelFrame
        ))
        XCTAssertTrue(CheatSheetController.shouldDismissOnLocalMouseDown(
            screenPoint: NSPoint(x: 950, y: 300),
            panelFrame: panelFrame
        ))
        XCTAssertTrue(CheatSheetController.shouldDismissOnLocalMouseDown(
            screenPoint: NSPoint(x: 500, y: 50),
            panelFrame: panelFrame
        ))
        XCTAssertTrue(CheatSheetController.shouldDismissOnLocalMouseDown(
            screenPoint: NSPoint(x: 500, y: 300),
            panelFrame: nil
        ))
    }
}
