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
