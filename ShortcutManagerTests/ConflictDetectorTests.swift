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

    // MARK: Edge cases

    private func menu(_ domain: String, _ title: String, combo: KeyCombo?, enabled: Bool = true) -> ShortcutEntry {
        ShortcutEntry(
            source: .appMenu(domain: domain, menuTitle: title),
            title: title,
            category: domain,
            combo: combo,
            isEnabled: enabled
        )
    }

    private func system(_ id: Int, _ title: String, combo: KeyCombo?, enabled: Bool = true, readOnly: Bool = false) -> ShortcutEntry {
        ShortcutEntry(
            source: .system(id: id),
            title: title,
            category: "System",
            combo: combo,
            isEnabled: enabled,
            isReadOnly: readOnly
        )
    }

    func testDisabledEntriesNeverFormConflictGroups() {
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_D), modifiers: [.command])
        let entries = [
            system(1, "Enabled", combo: combo),
            system(2, "Disabled A", combo: combo, enabled: false),
            system(3, "Disabled B", combo: combo, enabled: false)
        ]
        XCTAssertTrue(ConflictDetector.detect(entries).isEmpty)
        XCTAssertTrue(ConflictDetector.conflicts(for: combo, scope: nil, excluding: nil, in: [entries[1], entries[2]]).isEmpty)
    }

    func testNilComboEntriesAreIgnored() {
        let entries = [
            system(1, "Unassigned A", combo: nil),
            system(2, "Unassigned B", combo: nil),
            menu("com.apple.Safari", "Unassigned C", combo: nil)
        ]
        XCTAssertTrue(ConflictDetector.detect(entries).isEmpty)
    }

    func testSameComboInDifferentAppScopesYieldsOneGroupPerScope() {
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_Y), modifiers: [.control, .command])
        let entries = [
            menu("com.apple.Safari", "Safari One", combo: combo),
            menu("com.apple.Safari", "Safari Two", combo: combo),
            menu("com.apple.finder", "Finder One", combo: combo),
            menu("com.apple.finder", "Finder Two", combo: combo),
            menu("com.apple.TextEdit", "TextEdit Alone", combo: combo)
        ]
        let groups = ConflictDetector.detect(entries)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(Set(groups.compactMap(\.scope)), ["com.apple.Safari", "com.apple.finder"])
        XCTAssertTrue(groups.allSatisfy { $0.entries.count == 2 })
        XCTAssertFalse(groups.flatMap(\.entries).contains { $0.title == "TextEdit Alone" })
    }

    func testGlobalAppMenuDomainIsTreatedAsGlobalScope() {
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_G), modifiers: [.command, .option])
        let global = menu(PreferenceDomains.global, "Global Item", combo: combo)
        let perApp = menu("com.apple.Safari", "Safari Item", combo: combo)
        XCTAssertNil(global.conflictScope)
        XCTAssertEqual(perApp.conflictScope, "com.apple.Safari")

        let groups = ConflictDetector.detect([global, perApp])
        XCTAssertEqual(groups.count, 1)
        XCTAssertNil(groups.first?.scope)
        XCTAssertEqual(groups.first?.entries.map(\.title), ["Global Item", "Safari Item"])
    }

    func testConflictsForGlobalQueryScopeOverlapsEveryAppAndHonoursNilExcludingID() {
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_H), modifiers: [.control, .option])
        let safari = menu("com.apple.Safari", "Safari", combo: combo)
        let finder = menu("com.apple.finder", "Finder", combo: combo)
        let global = system(7, "Global", combo: combo)
        let other = system(8, "Other combo", combo: KeyCombo(keyCode: UInt16(kVK_ANSI_J), modifiers: [.control, .option]))
        let all = [safari, finder, global, other]

        // A global candidate overlaps every enabled entry with that combo
        XCTAssertEqual(
            Set(ConflictDetector.conflicts(for: combo, scope: nil, excluding: nil, in: all).map(\.id)),
            [safari.id, finder.id, global.id]
        )
        // Excluding the entry being edited removes only that entry
        XCTAssertEqual(
            Set(ConflictDetector.conflicts(for: combo, scope: nil, excluding: global.id, in: all).map(\.id)),
            [safari.id, finder.id]
        )
        // A Safari-scoped candidate overlaps Safari and the global entry, but not Finder
        XCTAssertEqual(
            Set(ConflictDetector.conflicts(for: combo, scope: "com.apple.Safari", excluding: nil, in: all).map(\.id)),
            [safari.id, global.id]
        )
        // Excluding an unknown id changes nothing
        XCTAssertEqual(
            ConflictDetector.conflicts(for: combo, scope: nil, excluding: "does-not-exist", in: all).count,
            3
        )
    }

    func testReadOnlySystemEntriesStillParticipateInConflicts() {
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_L), modifiers: [.command, .shift])
        let readOnly = system(11, "Legacy Encoded", combo: combo, readOnly: true)
        let editable = system(12, "Editable", combo: combo)
        let groups = ConflictDetector.detect([readOnly, editable])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(Set(groups[0].entries.map(\.id)), [readOnly.id, editable.id])
        XCTAssertTrue(groups[0].entries.contains { $0.isReadOnly })
    }

    func testSingleOrEmptyInputProducesNoGroupsAndGroupOrderingIsStable() {
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_N), modifiers: [.command])
        XCTAssertTrue(ConflictDetector.detect([]).isEmpty)
        XCTAssertTrue(ConflictDetector.detect([system(1, "Solo", combo: combo)]).isEmpty)

        let comboB = KeyCombo(keyCode: UInt16(kVK_ANSI_M), modifiers: [.command])
        let entries = [
            system(1, "Zulu", combo: combo), system(2, "Alpha", combo: combo),
            system(3, "Mike", combo: comboB), system(4, "Bravo", combo: comboB)
        ]
        let groups = ConflictDetector.detect(entries)
        XCTAssertEqual(groups.map { $0.entries.map(\.title) }, [["Alpha", "Zulu"], ["Bravo", "Mike"]])
        XCTAssertEqual(groups[0].id, "\(combo.keyCode)-\(combo.modifiers.rawValue)-*")
    }
}
