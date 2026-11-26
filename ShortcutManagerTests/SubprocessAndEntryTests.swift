import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

final class SubprocessAndEntryTests: XCTestCase {
    func testSubprocessSuccessAndOutput() async {
        let result = await Subprocess.run(executable: "/bin/echo", arguments: ["hello", "world"])
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertFalse(result.timedOut)
        XCTAssertEqual(result.output, "hello world")
        XCTAssertEqual(result.reason, .exited(0))
    }

    func testSubprocessNonZeroExit() async {
        let result = await Subprocess.run(executable: "/usr/bin/false")
        XCTAssertFalse(result.succeeded)
        XCTAssertNotEqual(result.exitCode, 0)
        XCTAssertFalse(result.timedOut)
        XCTAssertEqual(result.reason, .exited(result.exitCode))
    }

    func testSubprocessTimeoutTerminatesProcess() async {
        let result = await Subprocess.run(
            executable: "/bin/sleep",
            arguments: ["5"],
            timeout: .milliseconds(150)
        )
        XCTAssertFalse(result.succeeded)
        XCTAssertTrue(result.timedOut)
        XCTAssertEqual(result.reason, .timedOut)
    }

    func testSubprocessTimeoutEscalatesToSigkillAndReturnsWithOrphanedGrandchild() async {
        let sigtermIgnoredStart = ContinuousClock.now
        let killed = await Subprocess.run(
            executable: "/bin/zsh",
            arguments: ["-c", "trap '' TERM; sleep 20"],
            timeout: .milliseconds(150)
        )
        XCTAssertTrue(killed.timedOut)
        XCTAssertLessThan(ContinuousClock.now - sigtermIgnoredStart, .seconds(10))

        let orphanStart = ContinuousClock.now
        let orphan = await Subprocess.run(
            executable: "/bin/zsh",
            arguments: ["-c", "echo ready; sleep 8 &"],
            timeout: .seconds(15)
        )
        XCTAssertTrue(orphan.succeeded)
        XCTAssertEqual(orphan.output, "ready")
        XCTAssertLessThan(ContinuousClock.now - orphanStart, .seconds(5))
    }

    func testSubprocessCancellationTerminatesProcess() async {
        let start = ContinuousClock.now
        let task = Task {
            await Subprocess.run(executable: "/bin/sleep", arguments: ["20"], timeout: .seconds(30))
        }
        try? await Task.sleep(for: .milliseconds(100))
        task.cancel()
        let result = await task.value
        XCTAssertFalse(result.succeeded)
        XCTAssertFalse(result.timedOut)
        XCTAssertEqual(result.reason, .cancelled)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(10))
    }

    func testSubprocessTerminationReasons() async {
        let missing = await Subprocess.run(executable: "/nonexistent/binary/path")
        XCTAssertFalse(missing.succeeded)
        XCTAssertEqual(missing.exitCode, -1)
        XCTAssertFalse(missing.timedOut)
        if case .spawnFailed(let message) = missing.reason {
            XCTAssertFalse(message.isEmpty)
        } else {
            XCTFail("Expected .spawnFailed, got \(missing.reason)")
        }

        let exited = await Subprocess.run(executable: "/bin/echo", arguments: ["ok"])
        XCTAssertEqual(exited.reason, .exited(0))

        let timedOut = await Subprocess.run(executable: "/bin/sleep", arguments: ["5"], timeout: .milliseconds(100))
        XCTAssertEqual(timedOut.reason, .timedOut)

        let cancelTask = Task {
            await Subprocess.run(executable: "/bin/sleep", arguments: ["5"], timeout: .seconds(10))
        }
        try? await Task.sleep(for: .milliseconds(80))
        cancelTask.cancel()
        let cancelled = await cancelTask.value
        XCTAssertEqual(cancelled.reason, .cancelled)
    }

    func testInstalledAppsAndMenuPathHelpersAndActionRunnerValidation() async {
        XCTAssertEqual(InstalledApps.stripAppSuffix("test.apple.app"), "test.apple")
        XCTAssertEqual(InstalledApps.stripAppSuffix("Safari"), "Safari")

        let nested = "\u{1b}File\u{1b}Export as PDF…"
        XCTAssertEqual(AppMenuShortcutsProvider.editablePath(nested).text, "File>Export as PDF…")
        XCTAssertTrue(AppMenuShortcutsProvider.editablePath(nested).isNested)
        XCTAssertEqual(AppMenuShortcutsProvider.editablePath("Zoom").isNested, false)

        XCTAssertEqual(AppMenuShortcutsProvider.parseUserInput("File >   > Export…", useFullPath: true), "\u{1b}File\u{1b}Export…")
        XCTAssertEqual(AppMenuShortcutsProvider.parseUserInput("> >", useFullPath: true), "")

        let missingApp = await ActionRunner.run(HotkeyAction(kind: .launchApp, value: "com.example.DefinitelyMissingApp"))
        XCTAssertFalse(missingApp.success)
        XCTAssertTrue(missingApp.output.contains("App not found"))

        let invalidURL = await ActionRunner.run(HotkeyAction(kind: .openURL, value: "   "))
        XCTAssertFalse(invalidURL.success)
    }

    @MainActor
    func testShortcutEntryMatchesQueryAndComboFilter() {
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_T), modifiers: [.control, .option])
        let otherCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_N), modifiers: [.command])
        let entry = ShortcutEntry(
            source: .custom(UUID()),
            title: "Open Terminal",
            category: "Custom Hotkeys",
            combo: combo,
            isEnabled: true
        )

        XCTAssertTrue(entry.matches(query: ""))
        XCTAssertTrue(entry.matches(query: "terminal"))
        XCTAssertTrue(entry.matches(query: "custom"))
        XCTAssertFalse(entry.matches(query: "safari"))

        XCTAssertTrue(entry.matches(query: "", comboFilter: combo))
        XCTAssertFalse(entry.matches(query: "", comboFilter: otherCombo))
    }

    func testSubprocessOutputTruncationAndFastExit() async {
        let fastStart = ContinuousClock.now
        let fast = await Subprocess.run(executable: "/bin/echo", arguments: ["fast"])
        XCTAssertTrue(fast.succeeded)
        XCTAssertEqual(fast.output, "fast")
        XCTAssertLessThan(ContinuousClock.now - fastStart, .seconds(5))

        let overLimit = await Subprocess.run(
            executable: "/bin/zsh",
            arguments: ["-c", "dd if=/dev/zero bs=1024 count=1200 2>/dev/null | tr '\\0' 'A'"]
        )
        XCTAssertTrue(overLimit.succeeded)
        XCTAssertTrue(overLimit.output.hasSuffix("[output truncated]"))
        XCTAssertLessThanOrEqual(overLimit.output.count, Subprocess.maxOutputBytes + Subprocess.truncationMarker.count)
    }

    func testSubprocessPreCancelledTaskReturnsImmediately() async {
        let task = Task {
            await Subprocess.run(executable: "/bin/sleep", arguments: ["20"], timeout: .seconds(30))
        }
        task.cancel()
        let start = ContinuousClock.now
        let result = await task.value
        XCTAssertFalse(result.succeeded)
        XCTAssertEqual(result.exitCode, -1)
        XCTAssertEqual(result.reason, .cancelled)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(5))
    }

    @MainActor
    func testAppRelauncherCancellationAndSelfRejection() async {
        if let selfID = Bundle.main.bundleIdentifier {
            let selfRelaunch = await AppRelauncher.relaunch(bundleID: selfID)
            XCTAssertFalse(selfRelaunch)
        }

        let cancelledTask = Task { @MainActor in
            await AppRelauncher.relaunch(bundleID: "com.apple.Finder")
        }
        cancelledTask.cancel()
        let cancelledResult = await cancelledTask.value
        XCTAssertFalse(cancelledResult)
    }

    @MainActor
    func testCheatSheetControllerStateTransitionsAndHelpers() {
        let defaults = UserDefaults.standard
        let previousEnabled = defaults.object(forKey: AppSettingsKey.cheatSheetEnabled)
        let previousDuration = defaults.object(forKey: AppSettingsKey.cheatSheetHoldDuration)
        let controller = CheatSheetController.shared
        defer {
            controller.dismiss()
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

        // CapsLock and device-dependent bits are stripped cleanly
        let rawFlags: NSEvent.ModifierFlags = [.command, .capsLock, .numericPad, NSEvent.ModifierFlags(rawValue: 0x08)]
        XCTAssertEqual(CheatSheetController.normalizedModifierFlags(rawFlags), [.command, .numericPad])
        XCTAssertEqual(CheatSheetController.normalizedModifierFlags([.command, .capsLock]), .command)

        // Centered panel frame centers when fitting and clamps when exceeding visibleFrame
        let largeVisible = NSRect(x: 100, y: 50, width: 1400, height: 900)
        let centered = CheatSheetController.centeredPanelFrame(size: NSSize(width: 820, height: 520), in: largeVisible)
        XCTAssertEqual(centered, NSRect(x: 390, y: 240, width: 820, height: 520))

        let smallVisible = NSRect(x: 100, y: 50, width: 600, height: 400)
        let clamped = CheatSheetController.centeredPanelFrame(size: NSSize(width: 820, height: 520), in: smallVisible)
        XCTAssertEqual(clamped, smallVisible)

        // Preview mode transitions: showPreview() -> ignore flagsChanged -> dismiss()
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

        // Disabled cheat sheet ignores command-hold; CapsLock+Command schedules then releasing cancels cleanly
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

    func testAccessibilityMenuReaderHelpersAndComboDecoding() {
        // Unique MenuItemInfo IDs for duplicate paths and computed path properties
        let first = MenuItemInfo(path: ["Edit", "Find", "Duplicate"], combo: nil, isEnabled: true)
        let second = MenuItemInfo(path: ["Edit", "Find", "Duplicate"], combo: nil, isEnabled: true)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(first.title, "Duplicate")
        XCTAssertEqual(first.topMenu, "Edit")
        XCTAssertEqual(first.displayPath, "Edit ▸ Find ▸ Duplicate")

        let empty = MenuItemInfo(path: [], combo: nil, isEnabled: false)
        XCTAssertEqual(empty.title, "")
        XCTAssertEqual(empty.topMenu, "")
        XCTAssertEqual(empty.displayPath, "")

        let layout = KeyboardLayout.usANSI

        // Virtual key takes precedence and respects inverted Command bit (bit 3 == 1 means no Command)
        XCTAssertEqual(
            AccessibilityMenuReader.combo(cmdVirtualKey: kVK_F5, cmdChar: "A", cmdModifiers: 1 << 3, cmdGlyph: nil, layout: layout),
            KeyCombo(keyCode: UInt16(kVK_F5), modifiers: [])
        )

        // Out-of-range virtual key falls through to cmdChar / cmdGlyph without trapping
        XCTAssertEqual(
            AccessibilityMenuReader.combo(cmdVirtualKey: -1, cmdChar: nil, cmdModifiers: 0, cmdGlyph: 0x64, layout: layout),
            KeyCombo(keyCode: UInt16(kVK_LeftArrow), modifiers: [.command])
        )
        XCTAssertEqual(
            AccessibilityMenuReader.combo(cmdVirtualKey: 70000, cmdChar: nil, cmdModifiers: 1 << 3, cmdGlyph: 0x6F, layout: layout),
            KeyCombo(keyCode: UInt16(kVK_F1), modifiers: [])
        )
        XCTAssertNil(
            AccessibilityMenuReader.combo(cmdVirtualKey: 0xFFFF, cmdChar: nil, cmdModifiers: 0, cmdGlyph: 0x9999, layout: layout)
        )

        // Special cmdChar & non-US shifted cmdChar
        XCTAssertEqual(
            AccessibilityMenuReader.combo(cmdVirtualKey: nil, cmdChar: "⎋", cmdModifiers: 0, cmdGlyph: nil, layout: layout),
            KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: [.command])
        )
        let azerty = KeyboardLayout(
            charsByKeyCode: [UInt16(kVK_ANSI_1): "&"],
            shiftedCharsByKeyCode: [UInt16(kVK_ANSI_1): "1"]
        )
        XCTAssertEqual(
            AccessibilityMenuReader.combo(cmdVirtualKey: nil, cmdChar: "1", cmdModifiers: 0, cmdGlyph: nil, layout: azerty),
            KeyCombo(keyCode: UInt16(kVK_ANSI_1), modifiers: [.command, .shift])
        )
    }
}
