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

    func testAXMenuModifiersBit3InvertedCommandFlag() {
        // bit 3 == 0 means Command is present; bit 3 == 1 means no Command
        XCTAssertEqual(Modifiers(axMenuModifiers: 0), [.command])
        XCTAssertEqual(Modifiers(axMenuModifiers: 1 << 3), [])
        XCTAssertEqual(Modifiers(axMenuModifiers: (1 << 0) | (1 << 1) | (1 << 2)), [.shift, .option, .control, .command])
        XCTAssertEqual(Modifiers(axMenuModifiers: (1 << 0) | (1 << 3)), [.shift])
    }

    func testHotkeyValidityAndUserKeyEquivalentEdgeCases() {
        let layout = KeyboardLayout.usANSI

        XCTAssertTrue(KeyCombo(keyCode: UInt16(kVK_F5), modifiers: []).isValidHotkey)
        XCTAssertTrue(KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command]).isValidHotkey)
        XCTAssertFalse(KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: []).isValidHotkey)
        XCTAssertFalse(KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.shift]).isValidHotkey)
        XCTAssertFalse(KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.function]).isValidHotkey)

        // Uppercase letter in NSUserKeyEquivalents implies Shift, and '#' keypad prefix is ignored
        XCTAssertEqual(
            KeyCombo(userKeyEquivalent: "@P", layout: layout),
            KeyCombo(keyCode: UInt16(kVK_ANSI_P), modifiers: [.command, .shift])
        )
        XCTAssertEqual(
            KeyCombo(userKeyEquivalent: "#@k", layout: layout),
            KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command])
        )
        XCTAssertNil(KeyCombo(userKeyEquivalent: "?k", layout: layout))

        // SpecialKeys aliases
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "@↩", layout: layout)?.keyCode, UInt16(kVK_Return))
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "@\n", layout: layout)?.keyCode, UInt16(kVK_Return))
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "@␣", layout: layout)?.keyCode, UInt16(kVK_Space))
    }

    @MainActor
    func testHotKeyCenterRejectsBareNonFunctionKeysAndStripsFunctionModifier() {
        let bareLetter = KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [])
        XCTAssertThrowsError(try HotKeyCenter.shared.register(bareLetter, handler: {})) { error in
            guard case HotKeyCenter.RegistrationError.invalidCombo = error else {
                return XCTFail("Expected invalidCombo, got \(error)")
            }
        }

        let fnOnlyLetter = KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.function])
        XCTAssertThrowsError(try HotKeyCenter.shared.register(fnOnlyLetter, handler: {})) { error in
            guard case HotKeyCenter.RegistrationError.invalidCombo = error else {
                return XCTFail("Expected invalidCombo, got \(error)")
            }
        }
    }
}
