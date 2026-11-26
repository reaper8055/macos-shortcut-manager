import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

@MainActor
final class ShortcutEntryTests: XCTestCase {
    func testMatchesQueryAndComboFilter() {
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

        let systemCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .option])
        let systemEntry = ShortcutEntry(
            source: .system(id: 64),
            title: "Spotlight",
            category: "Spotlight",
            combo: systemCombo,
            isEnabled: true
        )
        XCTAssertTrue(systemEntry.matches(query: "spotlight", comboFilter: systemCombo, layout: .usANSI))
    }
}
