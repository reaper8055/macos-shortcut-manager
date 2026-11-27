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

    func testMatchesTypedWordsAndComboNames() {
        let lockScreen = ShortcutEntry(
            source: .appMenu(domain: PreferenceDomains.global, menuTitle: "Lock Screen"),
            title: "Lock Screen",
            category: "All Applications",
            combo: KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: [.command]),
            isEnabled: true
        )
        let optEscape = ShortcutEntry(
            source: .custom(UUID()),
            title: "Option Esc",
            category: "Custom Hotkeys",
            combo: KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: [.option]),
            isEnabled: true
        )
        let cmdSpace = ShortcutEntry(
            source: .system(id: 64),
            title: "Spotlight",
            category: "Spotlight",
            combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.command]),
            isEnabled: true
        )
        let optTab = ShortcutEntry(
            source: .custom(UUID()),
            title: "Switch",
            category: "Custom Hotkeys",
            combo: KeyCombo(keyCode: UInt16(kVK_Tab), modifiers: [.option]),
            isEnabled: true
        )
        let ctrlShiftDelete = ShortcutEntry(
            source: .custom(UUID()),
            title: "Purge",
            category: "Custom Hotkeys",
            combo: KeyCombo(keyCode: UInt16(kVK_Delete), modifiers: [.control, .shift]),
            isEnabled: true
        )
        let fwdDelete = ShortcutEntry(
            source: .custom(UUID()),
            title: "Erase Ahead",
            category: "Custom Hotkeys",
            combo: KeyCombo(keyCode: UInt16(kVK_ForwardDelete), modifiers: [.command]),
            isEnabled: true
        )
        let returnEntry = ShortcutEntry(
            source: .custom(UUID()),
            title: "Confirm",
            category: "Custom Hotkeys",
            combo: KeyCombo(keyCode: UInt16(kVK_Return), modifiers: [.command]),
            isEnabled: true
        )
        let keypadEnter = ShortcutEntry(
            source: .custom(UUID()),
            title: "Evaluate",
            category: "Custom Hotkeys",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_KeypadEnter), modifiers: [.command]),
            isEnabled: true
        )
        let fnF1 = ShortcutEntry(
            source: .custom(UUID()),
            title: "Help Trigger",
            category: "Custom Hotkeys",
            combo: KeyCombo(keyCode: UInt16(kVK_F1), modifiers: []),
            isEnabled: true
        )
        let cmdF1 = ShortcutEntry(
            source: .custom(UUID()),
            title: "Alt Help",
            category: "Custom Hotkeys",
            combo: KeyCombo(keyCode: UInt16(kVK_F1), modifiers: [.command]),
            isEnabled: true
        )
        let pageUp = ShortcutEntry(
            source: .custom(UUID()),
            title: "Scroll",
            category: "Custom Hotkeys",
            combo: KeyCombo(keyCode: UInt16(kVK_PageUp), modifiers: [.control]),
            isEnabled: true
        )
        let leftArrow = ShortcutEntry(
            source: .system(id: 79),
            title: "Move left a space",
            category: "Mission Control",
            combo: KeyCombo(keyCode: UInt16(kVK_LeftArrow), modifiers: [.control]),
            isEnabled: true
        )

        XCTAssertTrue(lockScreen.matches(query: "escape", layout: .usANSI))
        XCTAssertTrue(lockScreen.matches(query: "esc", layout: .usANSI))
        XCTAssertTrue(lockScreen.matches(query: "cmd esc", layout: .usANSI))
        XCTAssertTrue(lockScreen.matches(query: "command escape", layout: .usANSI))
        XCTAssertFalse(optEscape.matches(query: "cmd esc", layout: .usANSI))

        XCTAssertTrue(cmdSpace.matches(query: "command space", layout: .usANSI))
        XCTAssertTrue(optTab.matches(query: "opt tab", layout: .usANSI))
        XCTAssertTrue(ctrlShiftDelete.matches(query: "ctrl shift delete", layout: .usANSI))
        XCTAssertTrue(ctrlShiftDelete.matches(query: "backspace", layout: .usANSI))
        XCTAssertFalse(fwdDelete.matches(query: "backspace", layout: .usANSI))
        XCTAssertTrue(fwdDelete.matches(query: "forward delete", layout: .usANSI))
        XCTAssertFalse(ctrlShiftDelete.matches(query: "forward delete", layout: .usANSI))
        XCTAssertTrue(returnEntry.matches(query: "return", layout: .usANSI))
        XCTAssertTrue(returnEntry.matches(query: "enter", layout: .usANSI))
        XCTAssertTrue(keypadEnter.matches(query: "enter", layout: .usANSI))
        XCTAssertTrue(keypadEnter.matches(query: "keypad enter", layout: .usANSI))
        XCTAssertTrue(fnF1.matches(query: "fn f1", layout: .usANSI))
        XCTAssertFalse(cmdF1.matches(query: "fn f1", layout: .usANSI))
        XCTAssertTrue(pageUp.matches(query: "page up", layout: .usANSI))
        XCTAssertTrue(leftArrow.matches(query: "left arrow", layout: .usANSI))
    }

    func testMatchesPastedCompactSpacedReorderedAndAlternateUnicodeSymbols() {
        let lockScreen = ShortcutEntry(
            source: .appMenu(domain: PreferenceDomains.global, menuTitle: "Lock Screen"),
            title: "Lock Screen",
            category: "All Applications",
            combo: KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: [.command]),
            isEnabled: true
        )
        let threeModG = ShortcutEntry(
            source: .custom(UUID()),
            title: "Run Action",
            category: "Custom Hotkeys",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_G), modifiers: [.control, .option, .command]),
            isEnabled: true
        )
        let optTab = ShortcutEntry(
            source: .custom(UUID()),
            title: "Switch",
            category: "Custom Hotkeys",
            combo: KeyCombo(keyCode: UInt16(kVK_Tab), modifiers: [.option]),
            isEnabled: true
        )
        let returnEntry = ShortcutEntry(
            source: .custom(UUID()),
            title: "Confirm",
            category: "Custom Hotkeys",
            combo: KeyCombo(keyCode: UInt16(kVK_Return), modifiers: []),
            isEnabled: true
        )
        let spaceEntry = ShortcutEntry(
            source: .custom(UUID()),
            title: "Preview",
            category: "Custom Hotkeys",
            combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]),
            isEnabled: true
        )
        let f1Entry = ShortcutEntry(
            source: .custom(UUID()),
            title: "Help",
            category: "Custom Hotkeys",
            combo: KeyCombo(keyCode: UInt16(kVK_F1), modifiers: []),
            isEnabled: true
        )
        let unassigned = ShortcutEntry(
            source: .custom(UUID()),
            title: "No Key",
            category: "Custom Hotkeys",
            combo: nil,
            isEnabled: true
        )

        XCTAssertTrue(lockScreen.matches(query: "⌘⎋", layout: .usANSI))
        XCTAssertTrue(lockScreen.matches(query: "⌘ ⎋", layout: .usANSI))
        XCTAssertTrue(lockScreen.matches(query: "⌘+⎋", layout: .usANSI))
        XCTAssertTrue(threeModG.matches(query: "⌃⌥⌘G", layout: .usANSI))
        XCTAssertTrue(threeModG.matches(query: "⌘⌥⌃G", layout: .usANSI))
        XCTAssertTrue(threeModG.matches(query: "⌃⌥", layout: .usANSI))
        XCTAssertTrue(optTab.matches(query: "⌥⇥", layout: .usANSI))
        XCTAssertTrue(optTab.matches(query: "⇤", layout: .usANSI))
        XCTAssertTrue(returnEntry.matches(query: "⏎", layout: .usANSI))
        XCTAssertTrue(returnEntry.matches(query: "↵", layout: .usANSI))
        XCTAssertTrue(spaceEntry.matches(query: "␣", layout: .usANSI))
        XCTAssertTrue(f1Entry.matches(query: "🌐F1", layout: .usANSI))
        XCTAssertTrue(f1Entry.matches(query: "🌐\u{FE0F}F1", layout: .usANSI))
        XCTAssertFalse(unassigned.matches(query: "⌘⎋", layout: .usANSI))
    }

    func testFilterCriteriaIsEmptyAndFacetLabels() {
        var criteria = ShortcutFilterCriteria()
        XCTAssertTrue(criteria.isEmpty)

        criteria.query = "   \n\t  "
        XCTAssertTrue(criteria.isEmpty)

        criteria.query = "spotlight"
        XCTAssertFalse(criteria.isEmpty)
        criteria.query = ""

        criteria.comboFilter = KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.command])
        XCTAssertFalse(criteria.isEmpty)
        criteria.comboFilter = nil

        criteria.sourceFilter = .system
        XCTAssertFalse(criteria.isEmpty)
        criteria.sourceFilter = .all

        criteria.categoryFilter = "Mission Control"
        XCTAssertFalse(criteria.isEmpty)
        criteria.categoryFilter = nil

        criteria.enabledFilter = .disabled
        XCTAssertFalse(criteria.isEmpty)
        criteria.enabledFilter = .all

        criteria.modifiedOnly = true
        XCTAssertFalse(criteria.isEmpty)
        criteria.modifiedOnly = false
        XCTAssertTrue(criteria.isEmpty)

        XCTAssertEqual(ShortcutSourceFilter.all.displayLabel, "All Sources")
        XCTAssertEqual(ShortcutSourceFilter.system.displayLabel, "System")
        XCTAssertEqual(ShortcutSourceFilter.appMenu.displayLabel, "App Menus")
        XCTAssertEqual(ShortcutSourceFilter.custom.displayLabel, "Custom Hotkeys")

        XCTAssertEqual(ShortcutSourceFilter.all.chipLabel, "Source")
        XCTAssertEqual(ShortcutSourceFilter.system.chipLabel, "System")
        XCTAssertEqual(ShortcutSourceFilter.appMenu.chipLabel, "App Menus")
        XCTAssertEqual(ShortcutSourceFilter.custom.chipLabel, "Custom")

        XCTAssertEqual(ShortcutEnabledFilter.all.displayLabel, "All States")
        XCTAssertEqual(ShortcutEnabledFilter.enabled.displayLabel, "Enabled Only")
        XCTAssertEqual(ShortcutEnabledFilter.disabled.displayLabel, "Disabled Only")

        XCTAssertEqual(ShortcutEnabledFilter.all.chipLabel, "State")
        XCTAssertEqual(ShortcutEnabledFilter.enabled.chipLabel, "Enabled")
        XCTAssertEqual(ShortcutEnabledFilter.disabled.chipLabel, "Disabled")
    }

    func testAdditionalSearchCategoryRespectsComboFilter() {
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_G), modifiers: [.control, .option])
        let otherCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_H), modifiers: [.control, .option])
        let entry = ShortcutEntry(
            source: .custom(UUID()),
            title: "Build Runner",
            category: "Custom Hotkeys",
            combo: combo,
            isEnabled: true
        )

        XCTAssertTrue(entry.matches(
            query: "shell",
            comboFilter: nil,
            additionalSearchCategory: "Run Shell Script",
            layout: .usANSI
        ))
        XCTAssertTrue(entry.matches(
            query: "shell",
            comboFilter: combo,
            additionalSearchCategory: "Run Shell Script",
            layout: .usANSI
        ))
        XCTAssertFalse(entry.matches(
            query: "shell",
            comboFilter: otherCombo,
            additionalSearchCategory: "Run Shell Script",
            layout: .usANSI
        ))
    }
}
