import AppKit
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

    func testSymbolicParametersBoundaryInputsReturnNil() {
        // Boundary parameter arrays must never trap or overflow UInt16
        XCTAssertNil(KeyCombo(symbolicParameters: []))
        XCTAssertNil(KeyCombo(symbolicParameters: [65535]))
        XCTAssertNil(KeyCombo(symbolicParameters: [65535, -1, 0]))
        XCTAssertNil(KeyCombo(symbolicParameters: [65535, 65535, 0]))
        XCTAssertNil(KeyCombo(symbolicParameters: [65535, 70000, 0]))
        XCTAssertNil(KeyCombo(symbolicParameters: [65535, Int.max, 0]))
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

        // JIS Eisu & Kana aliases and symbolic round-trip
        let eisu = KeyCombo(keyCode: UInt16(kVK_JIS_Eisu), modifiers: [.command])
        let kana = KeyCombo(keyCode: UInt16(kVK_JIS_Kana), modifiers: [.command])
        XCTAssertNil(eisu.userKeyEquivalent(layout: layout))
        XCTAssertNil(kana.userKeyEquivalent(layout: layout))
        XCTAssertEqual(SpecialKeys.byUserKeyEquivalent["英数"]?.keyCode, UInt16(kVK_JIS_Eisu))
        XCTAssertEqual(SpecialKeys.byUserKeyEquivalent["かな"]?.keyCode, UInt16(kVK_JIS_Kana))
        XCTAssertEqual(KeyCombo(symbolicParameters: eisu.symbolicParameters(layout: layout)), eisu)
        XCTAssertEqual(KeyCombo(symbolicParameters: kana.symbolicParameters(layout: layout)), kana)
    }

    func testMenuKeyShiftedPunctuation() {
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
    }

    func testOfficialAppleUnicodeScalarDisplayGlyphs() {
        let layout = KeyboardLayout.usANSI

        func scalarValue(_ s: String) -> UInt32? {
            let scalars = Array(s.unicodeScalars)
            return scalars.count == 1 ? scalars[0].value : nil
        }

        XCTAssertEqual(scalarValue(Modifiers.command.symbols), 0x2318) // ⌘
        XCTAssertEqual(scalarValue(Modifiers.shift.symbols), 0x21E7)   // ⇧
        XCTAssertEqual(scalarValue(Modifiers.option.symbols), 0x2325)  // ⌥
        XCTAssertEqual(scalarValue(Modifiers.control.symbols), 0x2303) // ⌃

        let expectedSpecialScalars: [(Int, UInt32)] = [
            (kVK_Escape, 0x238B),          // ⎋
            (kVK_Return, 0x21A9),          // ↩
            (kVK_ANSI_KeypadEnter, 0x2324),// ⌤
            (kVK_Delete, 0x232B),          // ⌫
            (kVK_ForwardDelete, 0x2326),   // ⌦
            (kVK_Tab, 0x21E5),             // ⇥
            (kVK_Home, 0x2196),            // ↖
            (kVK_End, 0x2198),             // ↘
            (kVK_PageUp, 0x21DE),          // ⇞
            (kVK_PageDown, 0x21DF),        // ⇟
            (kVK_LeftArrow, 0x2190),       // ←
            (kVK_RightArrow, 0x2192),      // →
            (kVK_UpArrow, 0x2191),         // ↑
            (kVK_DownArrow, 0x2193),       // ↓
            (kVK_ANSI_KeypadClear, 0x2327) // ⌧
        ]
        for (code, expectedScalar) in expectedSpecialScalars {
            let name = KeyCombo(keyCode: UInt16(code), modifiers: []).keyName(layout: layout)
            XCTAssertEqual(scalarValue(name), expectedScalar, "Unexpected Unicode scalar for keyCode \(code)")
        }
        XCTAssertEqual(KeyCombo(keyCode: UInt16(kVK_Space), modifiers: []).keyName(layout: layout), "Space")
    }

    func testEscapeAndDeleteUserKeyEquivalentsAndLegacyAliases() {
        let layout = KeyboardLayout.usANSI

        let cmdEsc = KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: [.command])
        XCTAssertEqual(cmdEsc.userKeyEquivalent(layout: layout), "@\u{1B}")
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "@\u{1B}", layout: layout), cmdEsc)
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "@\u{238B}", layout: layout), cmdEsc)

        let shiftCmdEsc = KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: [.shift, .command])
        XCTAssertEqual(shiftCmdEsc.userKeyEquivalent(layout: layout), "$@\u{1B}")
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "$@\u{1B}", layout: layout), shiftCmdEsc)
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "$@⎋", layout: layout), shiftCmdEsc)

        let cmdDelete = KeyCombo(keyCode: UInt16(kVK_Delete), modifiers: [.command])
        XCTAssertEqual(cmdDelete.userKeyEquivalent(layout: layout), "@\u{7F}")
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "@\u{7F}", layout: layout), cmdDelete)
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "@\u{08}", layout: layout), cmdDelete)
        XCTAssertEqual(KeyCombo(userKeyEquivalent: "@⌫", layout: layout), cmdDelete)
    }

    func testUserKeyEquivalentRejectsMultiCharAndBarePrefixStrings() {
        let layout = KeyboardLayout.usANSI

        XCTAssertNil(KeyCombo(userKeyEquivalent: "@F5", layout: layout))
        XCTAssertNil(KeyCombo(userKeyEquivalent: "@Space", layout: layout))
        XCTAssertNil(KeyCombo(userKeyEquivalent: "@ab", layout: layout))
        XCTAssertNil(KeyCombo(userKeyEquivalent: "@a\u{0301}", layout: layout))
        XCTAssertNil(KeyCombo(userKeyEquivalent: "@\r\n", layout: layout))
        XCTAssertNil(KeyCombo(userKeyEquivalent: "#@F5", layout: layout))
        XCTAssertNil(KeyCombo(userKeyEquivalent: "@", layout: layout))
        XCTAssertNil(KeyCombo(userKeyEquivalent: "$", layout: layout))
        XCTAssertNil(KeyCombo(userKeyEquivalent: "#", layout: layout))
        XCTAssertEqual(
            KeyCombo(userKeyEquivalent: "@@", layout: layout),
            KeyCombo(keyCode: UInt16(kVK_ANSI_2), modifiers: [.command, .shift])
        )
    }

    @MainActor
    func testAppKitNSMenuPerformKeyEquivalentForEscapeAndDelete() throws {
        final class MenuTarget: NSObject {
            var triggeredCount = 0
            @objc func handleAction(_ sender: Any?) { triggeredCount += 1 }
        }

        let layout = KeyboardLayout.usANSI
        let target = MenuTarget()

        let cmdEsc = KeyCombo(keyCode: UInt16(kVK_Escape), modifiers: [.command])
        let escEncoded = try XCTUnwrap(cmdEsc.userKeyEquivalent(layout: layout))
        XCTAssertEqual(escEncoded, "@\u{1B}")

        let escMenu = NSMenu(title: "EscapeMenu")
        let escItem = NSMenuItem(
            title: "SMTest_Escape_\(UUID().uuidString)",
            action: #selector(MenuTarget.handleAction(_:)),
            keyEquivalent: String(escEncoded.dropFirst())
        )
        escItem.target = target
        escItem.keyEquivalentModifierMask = [.command]
        escMenu.addItem(escItem)

        let escEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "\u{1B}",
            charactersIgnoringModifiers: "\u{1B}",
            isARepeat: false,
            keyCode: UInt16(kVK_Escape)
        ))
        XCTAssertTrue(escMenu.performKeyEquivalent(with: escEvent))
        XCTAssertEqual(target.triggeredCount, 1)

        // Legacy display glyph "⎋" (U+238B) does not trigger real kVK_Escape events
        let legacyEscMenu = NSMenu(title: "LegacyEscapeMenu")
        let legacyEscItem = NSMenuItem(
            title: "SMTest_LegacyEscape_\(UUID().uuidString)",
            action: #selector(MenuTarget.handleAction(_:)),
            keyEquivalent: "\u{238B}"
        )
        legacyEscItem.target = target
        legacyEscItem.keyEquivalentModifierMask = [.command]
        legacyEscMenu.addItem(legacyEscItem)
        XCTAssertFalse(legacyEscMenu.performKeyEquivalent(with: escEvent))

        let cmdDelete = KeyCombo(keyCode: UInt16(kVK_Delete), modifiers: [.command])
        let delEncoded = try XCTUnwrap(cmdDelete.userKeyEquivalent(layout: layout))
        XCTAssertEqual(delEncoded, "@\u{7F}")

        let delMenu = NSMenu(title: "DeleteMenu")
        let delItem = NSMenuItem(
            title: "SMTest_Delete_\(UUID().uuidString)",
            action: #selector(MenuTarget.handleAction(_:)),
            keyEquivalent: String(delEncoded.dropFirst())
        )
        delItem.target = target
        delItem.keyEquivalentModifierMask = [.command]
        delMenu.addItem(delItem)

        let delEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "\u{7F}",
            charactersIgnoringModifiers: "\u{7F}",
            isARepeat: false,
            keyCode: UInt16(kVK_Delete)
        ))
        XCTAssertTrue(delMenu.performKeyEquivalent(with: delEvent))
        XCTAssertEqual(target.triggeredCount, 2)

        // Legacy U+0008 backspace does not trigger real hardware kVK_Delete events
        let legacyDelMenu = NSMenu(title: "LegacyDeleteMenu")
        let legacyDelItem = NSMenuItem(
            title: "SMTest_LegacyDelete_\(UUID().uuidString)",
            action: #selector(MenuTarget.handleAction(_:)),
            keyEquivalent: "\u{08}"
        )
        legacyDelItem.target = target
        legacyDelItem.keyEquivalentModifierMask = [.command]
        legacyDelMenu.addItem(legacyDelItem)
        XCTAssertFalse(legacyDelMenu.performKeyEquivalent(with: delEvent))
    }
}
