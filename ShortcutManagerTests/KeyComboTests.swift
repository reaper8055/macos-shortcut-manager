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

        let fnPlusCmdLetter = KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.command, .function])
        XCTAssertThrowsError(try HotKeyCenter.shared.register(fnPlusCmdLetter, handler: {})) { error in
            guard case HotKeyCenter.RegistrationError.unsupportedModifier = error else {
                return XCTFail("Expected unsupportedModifier, got \(error)")
            }
        }
    }

    func testShiftedSymbolsAndNonUSLayoutUserKeyEquivalent() {
        let layout = KeyboardLayout.usANSI
        XCTAssertEqual(
            KeyCombo(userKeyEquivalent: "@?", layout: layout),
            KeyCombo(keyCode: UInt16(kVK_ANSI_Slash), modifiers: [.command, .shift])
        )
        XCTAssertEqual(
            KeyCombo(userKeyEquivalent: "@+", layout: layout),
            KeyCombo(keyCode: UInt16(kVK_ANSI_Equal), modifiers: [.command, .shift])
        )

        // AZERTY-style layout where unshifted top-row key is '&' and shifted is '1'
        let azertyDigits = KeyboardLayout(
            charsByKeyCode: [UInt16(kVK_ANSI_1): "&"],
            shiftedCharsByKeyCode: [UInt16(kVK_ANSI_1): "1"]
        )
        XCTAssertEqual(
            KeyCombo(userKeyEquivalent: "@1", layout: azertyDigits),
            KeyCombo(keyCode: UInt16(kVK_ANSI_1), modifiers: [.command, .shift])
        )
    }

    func testCodableNormalizesFunctionAndNumericPadModifiers() throws {
        // Modifiers rawValue: .command (8) | .function (16) = 24
        let json = """
        {"keyCode": \(kVK_LeftArrow), "modifiers": 24}
        """
        let decoded = try JSONDecoder().decode(KeyCombo.self, from: Data(json.utf8))
        XCTAssertEqual(decoded, KeyCombo(keyCode: UInt16(kVK_LeftArrow), modifiers: [.command]))
        XCTAssertFalse(decoded.modifiers.contains(.function))
    }

    func testKeypadUserKeyEquivalentAndSymbolicNumPadRoundTrip() {
        let layout = KeyboardLayout.usANSI
        let numPad1 = KeyCombo(keyCode: UInt16(kVK_ANSI_Keypad1), modifiers: [.command])
        XCTAssertEqual(numPad1.userKeyEquivalent(layout: layout), "#@1")
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "#@1", layout: layout), numPad1)

        // Symbolic parameters preserve 0x200000 (symbolicNumPad)
        let mask = Modifiers.symbolicCommand | Modifiers.symbolicNumPad
        let mods = Modifiers(symbolicMask: mask)
        XCTAssertTrue(mods.contains(.numericPad))
        XCTAssertEqual(mods.symbolicMask, mask)

        let symbolicDecoded = KeyCombo(symbolicParameters: [65535, kVK_ANSI_Keypad1, mask])
        XCTAssertEqual(symbolicDecoded, numPad1)
        let roundTrippedParams = symbolicDecoded?.symbolicParameters(layout: layout)
        XCTAssertEqual(roundTrippedParams?[2], mask)
    }

    func testJISEisuAndKanaSpecialKeys() {
        let layout = KeyboardLayout.usANSI
        XCTAssertEqual(KeyCombo(keyCode: UInt16(kVK_JIS_Eisu), modifiers: []).keyName(layout: layout), "Eisu")
        XCTAssertEqual(KeyCombo(keyCode: UInt16(kVK_JIS_Kana), modifiers: []).keyName(layout: layout), "Kana")
    }

    func testAccessibilityMenuReaderInfersShiftAndShiftedSymbols() {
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

    @MainActor
    func testHotKeyCenterDetectsIntraAppDuplicateBeforeBlamingOtherApp() throws {
        let combo = KeyCombo(keyCode: UInt16(kVK_F19), modifiers: [.control, .option, .command])
        let token = try HotKeyCenter.shared.register(combo, handler: {})
        defer { HotKeyCenter.shared.unregister(token) }

        XCTAssertThrowsError(try HotKeyCenter.shared.register(combo, handler: {})) { error in
            guard case HotKeyCenter.RegistrationError.alreadyRegisteredInApp = error else {
                return XCTFail("Expected alreadyRegisteredInApp, got \(error)")
            }
        }
    }
}
