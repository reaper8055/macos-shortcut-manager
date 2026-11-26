import AppKit
import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

final class AccessibilityMenuReaderTests: XCTestCase {
    func testMenuItemInfoPathPropertiesAndUniqueIDs() {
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
    }

    func testComboDecodingVirtualKeyAndFallbacks() {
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
    }

    func testComboDecodingSpecialCharsAndNonUSLayouts() {
        let layout = KeyboardLayout.usANSI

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

    func testComboDecodingInfersShiftAndShiftedSymbols() {
        let layout = KeyboardLayout.usANSI
        XCTAssertEqual(
            AccessibilityMenuReader.combo(cmdVirtualKey: nil, cmdChar: "P", cmdModifiers: 0, cmdGlyph: nil, layout: layout),
            KeyCombo(keyCode: UInt16(kVK_ANSI_P), modifiers: [.command, .shift])
        )
        XCTAssertEqual(
            AccessibilityMenuReader.combo(cmdVirtualKey: nil, cmdChar: "?", cmdModifiers: 0, cmdGlyph: nil, layout: layout),
            KeyCombo(keyCode: UInt16(kVK_ANSI_Slash), modifiers: [.command, .shift])
        )
    }

    func testComboDecodingJISEisuAndKana() {
        let layout = KeyboardLayout.usANSI
        let eisu = KeyCombo(keyCode: UInt16(kVK_JIS_Eisu), modifiers: [.command])
        let kana = KeyCombo(keyCode: UInt16(kVK_JIS_Kana), modifiers: [.command])

        XCTAssertEqual(
            AccessibilityMenuReader.combo(cmdVirtualKey: nil, cmdChar: "英数", cmdModifiers: 0, cmdGlyph: nil, layout: layout),
            eisu
        )
        XCTAssertEqual(
            AccessibilityMenuReader.combo(cmdVirtualKey: nil, cmdChar: "かな", cmdModifiers: 0, cmdGlyph: nil, layout: layout),
            kana
        )
    }

    @MainActor
    func testInProcessNSMenuReaderShiftedPunctuation() {
        let layout = KeyboardLayout.usANSI
        let menu = NSMenu(title: "Help")
        let helpItem = NSMenuItem(title: "Help Index", action: nil, keyEquivalent: "?")
        helpItem.keyEquivalentModifierMask = [.command]
        let zoomInItem = NSMenuItem(title: "Zoom In", action: nil, keyEquivalent: "+")
        zoomInItem.keyEquivalentModifierMask = [.command]
        menu.addItem(helpItem)
        menu.addItem(zoomInItem)

        var collected: [MenuItemInfo] = []
        InProcessMenuReader.collectNSMenu(menu: menu, path: ["Help"], depth: 1, maxDepth: 4, layout: layout, into: &collected)

        XCTAssertEqual(collected.count, 2)
        XCTAssertEqual(collected[0].path, ["Help", "Help Index"])
        XCTAssertEqual(collected[0].combo, KeyCombo(keyCode: UInt16(kVK_ANSI_Slash), modifiers: [.command, .shift]))
        XCTAssertEqual(collected[1].path, ["Help", "Zoom In"])
        XCTAssertEqual(collected[1].combo, KeyCombo(keyCode: UInt16(kVK_ANSI_Equal), modifiers: [.command, .shift]))
    }
}
