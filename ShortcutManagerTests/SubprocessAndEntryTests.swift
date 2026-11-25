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
    }

    func testSubprocessNonZeroExit() async {
        let result = await Subprocess.run(executable: "/usr/bin/false")
        XCTAssertFalse(result.succeeded)
        XCTAssertNotEqual(result.exitCode, 0)
        XCTAssertFalse(result.timedOut)
    }

    func testSubprocessTimeoutTerminatesProcess() async {
        let result = await Subprocess.run(
            executable: "/bin/sleep",
            arguments: ["5"],
            timeout: .milliseconds(150)
        )
        XCTAssertFalse(result.succeeded)
        XCTAssertTrue(result.timedOut)
    }

    func testSubprocessTimeoutEscalatesToSigkillAndReturnsWithOrphanedGrandchild() async {
        let sigtermIgnoredStart = Date()
        let killed = await Subprocess.run(
            executable: "/bin/zsh",
            arguments: ["-c", "trap '' TERM; sleep 5"],
            timeout: .milliseconds(150)
        )
        XCTAssertTrue(killed.timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(sigtermIgnoredStart), 2.5)

        let orphanStart = Date()
        let orphan = await Subprocess.run(
            executable: "/bin/zsh",
            arguments: ["-c", "echo ready; sleep 2 &"],
            timeout: .seconds(5)
        )
        XCTAssertTrue(orphan.succeeded)
        XCTAssertEqual(orphan.output, "ready")
        XCTAssertLessThan(Date().timeIntervalSince(orphanStart), 1.5)
    }

    func testSubprocessCancellationTerminatesProcess() async {
        let start = Date()
        let task = Task {
            await Subprocess.run(executable: "/bin/sleep", arguments: ["5"], timeout: .seconds(10))
        }
        try? await Task.sleep(for: .milliseconds(80))
        task.cancel()
        let result = await task.value
        XCTAssertFalse(result.succeeded)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2.5)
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
}
