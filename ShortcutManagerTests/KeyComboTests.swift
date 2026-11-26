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

    @MainActor
    func testHotKeyCenterRegistrationUnregisterAndUnregisterAllLifecycle() throws {
        defer { HotKeyCenter.shared.unregisterAll() }

        let combo1 = KeyCombo(keyCode: UInt16(kVK_F18), modifiers: [.control, .option, .command])
        let combo2 = KeyCombo(keyCode: UInt16(kVK_F19), modifiers: [.control, .option, .command])

        let token1 = try HotKeyCenter.shared.register(combo1, handler: {})
        let token2 = try HotKeyCenter.shared.register(combo2, handler: {})
        XCTAssertNotEqual(token1, token2)

        // NumericPad modifier is stripped before duplicate detection
        let combo1NumPad = KeyCombo(keyCode: UInt16(kVK_F18), modifiers: [.control, .option, .command, .numericPad])
        XCTAssertThrowsError(try HotKeyCenter.shared.register(combo1NumPad, handler: {})) { error in
            guard case HotKeyCenter.RegistrationError.alreadyRegisteredInApp = error else {
                return XCTFail("Expected alreadyRegisteredInApp, got \(error)")
            }
        }

        // Unregistering token1 frees combo1 for re-registration while keeping combo2 registered
        HotKeyCenter.shared.unregister(token1)
        let reregisteredToken1 = try HotKeyCenter.shared.register(combo1, handler: {})
        XCTAssertNotEqual(reregisteredToken1, token2)
        XCTAssertThrowsError(try HotKeyCenter.shared.register(combo2, handler: {})) { error in
            guard case HotKeyCenter.RegistrationError.alreadyRegisteredInApp = error else {
                return XCTFail("Expected alreadyRegisteredInApp, got \(error)")
            }
        }

        // unregisterAll clears all active registrations
        HotKeyCenter.shared.unregisterAll()
        let fresh1 = try HotKeyCenter.shared.register(combo1, handler: {})
        let fresh2 = try HotKeyCenter.shared.register(combo2, handler: {})
        XCTAssertNotEqual(fresh1, fresh2)
    }

    func testNonUSKeyboardLayoutsParsingDisplayAndRoundTrips() {
        let azerty = KeyboardLayout(
            charsByKeyCode: [
                UInt16(kVK_ANSI_A): "q",
                UInt16(kVK_ANSI_Q): "a",
                UInt16(kVK_ANSI_W): "z",
                UInt16(kVK_ANSI_Z): "w",
                UInt16(kVK_ANSI_1): "&",
                UInt16(kVK_ANSI_Slash): ":",
            ],
            shiftedCharsByKeyCode: [
                UInt16(kVK_ANSI_1): "1",
                UInt16(kVK_ANSI_Slash): "/",
            ]
        )

        let azertyQ = KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.command])
        XCTAssertEqual(azertyQ.keyName(layout: azerty), "Q")
        XCTAssertEqual(azertyQ.display(layout: azerty), "⌘ Q")
        XCTAssertEqual(azertyQ.symbolicParameters(layout: azerty), [Int(UnicodeScalar("q").value), kVK_ANSI_A, Modifiers.symbolicCommand])
        XCTAssertEqual(azertyQ.userKeyEquivalent(layout: azerty), "@q")
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "@q", layout: azerty), azertyQ)
        XCTAssertEqual(
            KeyCombo(userKeyEquivalent: "@Q", layout: azerty),
            KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.command, .shift])
        )

        let azertyShiftedOne = KeyCombo(keyCode: UInt16(kVK_ANSI_1), modifiers: [.command, .shift])
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "@1", layout: azerty), azertyShiftedOne)
        XCTAssertEqual(azertyShiftedOne.userKeyEquivalent(layout: azerty), "$@&")
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "$@&", layout: azerty), azertyShiftedOne)

        // German QWERTZ with non-ASCII unshifted key ('ß')
        let qwertz = KeyboardLayout(
            charsByKeyCode: [
                UInt16(kVK_ANSI_Y): "z",
                UInt16(kVK_ANSI_Z): "y",
                UInt16(kVK_ANSI_Minus): "ß",
            ],
            shiftedCharsByKeyCode: [
                UInt16(kVK_ANSI_Minus): "?",
            ]
        )
        let qwertzZ = KeyCombo(keyCode: UInt16(kVK_ANSI_Y), modifiers: [.control, .command])
        XCTAssertEqual(qwertzZ.keyName(layout: qwertz), "Z")
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "^@z", layout: qwertz), qwertzZ)

        let eszettCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_Minus), modifiers: [.command])
        XCTAssertEqual(eszettCombo.symbolicParameters(layout: qwertz), [KeyCombo.noKey, kVK_ANSI_Minus, Modifiers.symbolicCommand])
        XCTAssertEqual(eszettCombo.userKeyEquivalent(layout: qwertz), "@ß")
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "@ß", layout: qwertz), eszettCombo)
        XCTAssertEqual(
            KeyCombo(userKeyEquivalent: "@?", layout: qwertz),
            KeyCombo(keyCode: UInt16(kVK_ANSI_Minus), modifiers: [.command, .shift])
        )
    }

    func testShiftedSymbolsNumpadAndJISEdgeCases() {
        let layout = KeyboardLayout.usANSI

        // Shifted symbols round-trip via userKeyEquivalent
        let shiftedSlash = KeyCombo(userKeyEquivalent: "@?", layout: layout)
        XCTAssertEqual(shiftedSlash, KeyCombo(keyCode: UInt16(kVK_ANSI_Slash), modifiers: [.command, .shift]))
        XCTAssertEqual(shiftedSlash?.userKeyEquivalent(layout: layout), "$@/")
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "$@/", layout: layout), shiftedSlash)

        XCTAssertEqual(
            KeyCombo(userKeyEquivalent: "@~!", layout: layout),
            KeyCombo(keyCode: UInt16(kVK_ANSI_1), modifiers: [.command, .option, .shift])
        )
        XCTAssertEqual(
            KeyCombo(userKeyEquivalent: "^<", layout: layout),
            KeyCombo(keyCode: UInt16(kVK_ANSI_Comma), modifiers: [.control, .shift])
        )

        // Numpad keys: KeypadPlus, KeypadEnter aliases, KeypadClear
        let numPlus = KeyCombo(keyCode: UInt16(kVK_ANSI_KeypadPlus), modifiers: [.command, .numericPad])
        XCTAssertFalse(numPlus.modifiers.contains(.numericPad))
        XCTAssertEqual(numPlus.keyName(layout: layout), "Num+")
        XCTAssertEqual(numPlus.userKeyEquivalent(layout: layout), "#@+")
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "#@+", layout: layout), numPlus)

        let numEnter = KeyCombo(keyCode: UInt16(kVK_ANSI_KeypadEnter), modifiers: [.command])
        XCTAssertEqual(numEnter.userKeyEquivalent(layout: layout), "@\u{03}")
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "@\u{03}", layout: layout), numEnter)
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "@⌤", layout: layout), numEnter)
        let enterParams = numEnter.symbolicParameters(layout: layout)
        XCTAssertNotEqual(enterParams[2] & Modifiers.symbolicNumPad, 0)
        XCTAssertEqual(KeyCombo(symbolicParameters: enterParams), numEnter)

        let numClear = KeyCombo(keyCode: UInt16(kVK_ANSI_KeypadClear), modifiers: [.option])
        XCTAssertNil(numClear.userKeyEquivalent(layout: layout))
        XCTAssertEqual(numClear.keyName(layout: layout), "⌧")
        XCTAssertEqual(KeyCombo(symbolicParameters: numClear.symbolicParameters(layout: layout)), numClear)

        // JIS Eisu & Kana aliases, AccessibilityMenuReader lookup, and symbolic round-trip
        let eisu = KeyCombo(keyCode: UInt16(kVK_JIS_Eisu), modifiers: [.command])
        let kana = KeyCombo(keyCode: UInt16(kVK_JIS_Kana), modifiers: [.command])
        XCTAssertNil(eisu.userKeyEquivalent(layout: layout))
        XCTAssertNil(kana.userKeyEquivalent(layout: layout))
        XCTAssertEqual(SpecialKeys.byUserKeyEquivalent["英数"]?.keyCode, UInt16(kVK_JIS_Eisu))
        XCTAssertEqual(SpecialKeys.byUserKeyEquivalent["かな"]?.keyCode, UInt16(kVK_JIS_Kana))
        XCTAssertEqual(
            AccessibilityMenuReader.combo(cmdVirtualKey: nil, cmdChar: "英数", cmdModifiers: 0, cmdGlyph: nil, layout: layout),
            eisu
        )
        XCTAssertEqual(
            AccessibilityMenuReader.combo(cmdVirtualKey: nil, cmdChar: "かな", cmdModifiers: 0, cmdGlyph: nil, layout: layout),
            kana
        )
        XCTAssertEqual(KeyCombo(symbolicParameters: eisu.symbolicParameters(layout: layout)), eisu)
        XCTAssertEqual(KeyCombo(symbolicParameters: kana.symbolicParameters(layout: layout)), kana)
    }

    @MainActor
    func testMenuKeyAndInProcessNSMenuShiftedPunctuation() {
        let layout = KeyboardLayout.usANSI

        XCTAssertEqual(
            KeyCombo(menuKey: "?", modifiers: [.command], layout: layout),
            KeyCombo(keyCode: UInt16(kVK_ANSI_Slash), modifiers: [.command, .shift])
        )
        XCTAssertEqual(
            KeyCombo(menuKey: "+", modifiers: [.command], layout: layout),
            KeyCombo(keyCode: UInt16(kVK_ANSI_Equal), modifiers: [.command, .shift])
        )
        XCTAssertNil(KeyCombo(menuKey: "", modifiers: [.command], layout: layout))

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
