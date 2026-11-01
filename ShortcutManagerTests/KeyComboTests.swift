import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

final class KeyComboTests: XCTestCase {
    func testSymbolicParametersRoundTrip() {
        let layout = KeyboardLayout.usANSI
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_H), modifiers: [.control, .command])
        let params = combo.symbolicParameters(layout: layout)
        XCTAssertEqual(params[0], 104) // 'h'
        XCTAssertEqual(params[1], kVK_ANSI_H)
        XCTAssertEqual(params[2], Modifiers.symbolicControl | Modifiers.symbolicCommand)

        let decoded = KeyCombo(symbolicParameters: params)
        XCTAssertEqual(decoded, combo)
    }

    func testSymbolicNoKeyReturnsNil() {
        XCTAssertNil(KeyCombo(symbolicParameters: [65535, 65535, 0]))
    }

    func testArrowKeyImpliesFunctionFlag() {
        let layout = KeyboardLayout.usANSI
        let leftSpace = KeyCombo(keyCode: UInt16(kVK_LeftArrow), modifiers: [.control])
        let params = leftSpace.symbolicParameters(layout: layout)
        // Arrow keys include the secondary-fn flag in symbolichotkeys parameters
        XCTAssertNotEqual(params[2] & Modifiers.symbolicFunction, 0)
        // Decoding normalizes the implied fn flag back out so combos compare equal
        let roundTripped = KeyCombo(symbolicParameters: params)
        XCTAssertEqual(roundTripped, leftSpace)
    }

    func testUserKeyEquivalentRoundTrip() {
        let layout = KeyboardLayout.usANSI
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command, .option, .shift])
        let encoded = combo.userKeyEquivalent(layout: layout)
        XCTAssertEqual(encoded, "~$@k")
        let decoded = KeyCombo(userKeyEquivalent: encoded!, layout: layout)
        XCTAssertEqual(decoded, combo)
    }

    func testUserKeyEquivalentLockScreenEscapeGlyph() {
        let layout = KeyboardLayout.usANSI
        // Real value from `defaults read -g NSUserKeyEquivalents`: "@^\U238b" or "@\U238b"
        let decoded = KeyCombo(userKeyEquivalent: "@\u{238b}", layout: layout)
        XCTAssertEqual(decoded, KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: [.command]))
    }

    func testCarbonModifierFlags() {
        let mods: Modifiers = [.command, .shift, .option, .control]
        let carbon = mods.carbonFlags
        XCTAssertNotEqual(carbon & UInt32(cmdKey), 0)
        XCTAssertNotEqual(carbon & UInt32(shiftKey), 0)
        XCTAssertNotEqual(carbon & UInt32(optionKey), 0)
        XCTAssertNotEqual(carbon & UInt32(controlKey), 0)
    }
}
