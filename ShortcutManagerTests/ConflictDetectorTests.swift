import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

final class ConflictDetectorTests: XCTestCase {
    func testGlobalVsPerAppAndDisjointApps() {
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_T), modifiers: [.command, .option])

        let finderTab = ShortcutEntry(
            source: .appMenu(domain: "com.apple.finder", menuTitle: "Hide Toolbar"),
            title: "Hide Toolbar",
            category: "Finder",
            combo: combo,
            isEnabled: true
        )
        let safariTab = ShortcutEntry(
            source: .appMenu(domain: "com.apple.Safari", menuTitle: "Show Favorites Bar"),
            title: "Show Favorites Bar",
            category: "Safari",
            combo: combo,
            isEnabled: true
        )

        // Two different apps with the same menu shortcut do NOT conflict with each other
        XCTAssertTrue(ConflictDetector.detect([finderTab, safariTab]).isEmpty)

        // Adding a global custom hotkey with the same combo conflicts with both
        let customGlobal = ShortcutEntry(
            source: .custom(UUID()),
            title: "Open Terminal",
            category: "Custom Hotkeys",
            combo: combo,
            isEnabled: true
        )
        let groups = ConflictDetector.detect([finderTab, safariTab, customGlobal])
        XCTAssertEqual(groups.count, 1)
        XCTAssertNil(groups.first?.scope)
        XCTAssertEqual(groups.first?.entries.count, 3)
    }
}
