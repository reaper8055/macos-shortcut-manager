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

    func testSameAppScopeCollisionsIgnoreDisabledAndRespectExcludingID() {
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_B), modifiers: [.command, .shift])

        let safariOne = ShortcutEntry(
            source: .appMenu(domain: "com.apple.Safari", menuTitle: "Show Bookmarks"),
            title: "Show Bookmarks",
            category: "Safari",
            combo: combo,
            isEnabled: true
        )
        let safariTwo = ShortcutEntry(
            source: .appMenu(domain: "com.apple.Safari", menuTitle: "Show Favorites Bar"),
            title: "Show Favorites Bar",
            category: "Safari",
            combo: combo,
            isEnabled: true
        )
        let finderSameCombo = ShortcutEntry(
            source: .appMenu(domain: "com.apple.finder", menuTitle: "Show Path Bar"),
            title: "Show Path Bar",
            category: "Finder",
            combo: combo,
            isEnabled: true
        )
        let disabledSystem = ShortcutEntry(
            source: .system(id: 999),
            title: "Disabled Action",
            category: "System",
            combo: combo,
            isEnabled: false
        )

        let entries = [safariOne, safariTwo, finderSameCombo, disabledSystem]
        let groups = ConflictDetector.detect(entries)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.scope, "com.apple.Safari")
        XCTAssertEqual(groups.first?.entries.map(\.id).sorted(), [safariOne.id, safariTwo.id].sorted())

        // Excluding the entry being edited avoids self-conflict, while Finder in another scope does not clash
        let liveConflicts = ConflictDetector.conflicts(
            for: combo,
            scope: "com.apple.Safari",
            excluding: safariOne.id,
            in: entries
        )
        XCTAssertEqual(liveConflicts.map(\.id), [safariTwo.id])
    }
}
