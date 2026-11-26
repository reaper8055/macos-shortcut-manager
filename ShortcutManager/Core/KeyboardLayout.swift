import AppKit
import Carbon.HIToolbox

/// Description of a non-character key (arrows, F-keys, Return…).
struct SpecialKey: Sendable {
    let keyCode: UInt16
    /// Glyph or short label shown in the UI.
    let label: String
    /// Value written into NSUserKeyEquivalents (NSFunctionKey unicode or the char macOS uses), if representable.
    let userKeyEquivalent: String?
    /// Alternate spellings accepted when *reading* NSUserKeyEquivalents (e.g. glyphs written by System Settings).
    let aliases: [String]
    /// Lowercased keywords and alternate Unicode glyphs matched by shortcut search.
    let searchTerms: [String]
    /// ASCII value stored in symbolichotkeys parameters (65535 = none).
    let ascii: Int
    /// macOS sets the secondary-fn flag for these keys in symbolichotkeys; we treat it as implied.
    let impliesFunction: Bool
    /// macOS sets the numeric-pad flag (`0x200000`) for keypad keys in symbolichotkeys; we treat it as implied.
    let impliesNumericPad: Bool

    init(
        keyCode: UInt16,
        label: String,
        userKeyEquivalent: String?,
        aliases: [String],
        searchTerms: [String] = [],
        ascii: Int,
        impliesFunction: Bool,
        impliesNumericPad: Bool = false
    ) {
        self.keyCode = keyCode
        self.label = label
        self.userKeyEquivalent = userKeyEquivalent
        self.aliases = aliases
        self.searchTerms = searchTerms
        self.ascii = ascii
        self.impliesFunction = impliesFunction
        self.impliesNumericPad = impliesNumericPad
    }
}

enum SpecialKeys {
    private static func fn(_ offset: Int) -> String { u(0xF704 + offset) }
    private static func u(_ v: Int) -> String { UnicodeScalar(v).map(String.init) ?? "" }

    private static let keypadDefinitions: [(code: Int, char: String)] = [
        (kVK_ANSI_Keypad0, "0"), (kVK_ANSI_Keypad1, "1"), (kVK_ANSI_Keypad2, "2"), (kVK_ANSI_Keypad3, "3"),
        (kVK_ANSI_Keypad4, "4"), (kVK_ANSI_Keypad5, "5"), (kVK_ANSI_Keypad6, "6"), (kVK_ANSI_Keypad7, "7"),
        (kVK_ANSI_Keypad8, "8"), (kVK_ANSI_Keypad9, "9"), (kVK_ANSI_KeypadDecimal, "."),
        (kVK_ANSI_KeypadMultiply, "*"), (kVK_ANSI_KeypadPlus, "+"), (kVK_ANSI_KeypadDivide, "/"),
        (kVK_ANSI_KeypadMinus, "-"), (kVK_ANSI_KeypadEquals, "="),
    ]

    static let modifierSearchTerms: [String: Modifiers] = [
        "command": .command, "cmd": .command, "⌘": .command,
        "shift": .shift, "⇧": .shift,
        "option": .option, "opt": .option, "alt": .option, "⌥": .option,
        "control": .control, "ctrl": .control, "ctl": .control, "⌃": .control,
        "fn": .function, "function": .function, "globe": .function, "🌐": .function,
    ]

    static let modifierSymbolCharacters: Set<Character> = ["⌘", "⇧", "⌥", "⌃", "🌐"]

    static let specialSymbolCharacters: Set<Character> = [
        "⎋", "↩", "⏎", "↵", "⌤", "⌫", "⌦", "⇥", "⇤", "␣", "↖", "↘", "⇞", "⇟", "←", "→", "↑", "↓", "⌧"
    ]

    static let all: [SpecialKey] = {
        var keys: [SpecialKey] = [
            SpecialKey(
                keyCode: UInt16(kVK_Return),
                label: "↩",
                userKeyEquivalent: "\r",
                aliases: ["↩", "\n"],
                searchTerms: ["return", "enter", "ret", "↩", "⏎", "↵"],
                ascii: 65535,
                impliesFunction: false
            ),
            SpecialKey(
                keyCode: UInt16(kVK_Tab),
                label: "⇥",
                userKeyEquivalent: "\t",
                aliases: ["⇥"],
                searchTerms: ["tab", "⇥", "⇤"],
                ascii: 65535,
                impliesFunction: false
            ),
            SpecialKey(
                keyCode: UInt16(kVK_Space),
                label: "Space",
                userKeyEquivalent: " ",
                aliases: ["␣"],
                searchTerms: ["space", "spacebar", "␣"],
                ascii: 32,
                impliesFunction: false
            ),
            SpecialKey(
                keyCode: UInt16(kVK_Delete),
                label: "⌫",
                userKeyEquivalent: u(0x7F),
                aliases: ["⌫", u(0x08)],
                searchTerms: ["delete", "backspace", "bs", "⌫"],
                ascii: 65535,
                impliesFunction: false
            ),
            SpecialKey(
                keyCode: UInt16(kVK_Escape),
                label: "⎋",
                userKeyEquivalent: u(0x1B),
                aliases: ["⎋"],
                searchTerms: ["escape", "esc", "⎋"],
                ascii: 65535,
                impliesFunction: false
            ),
            SpecialKey(
                keyCode: UInt16(kVK_ForwardDelete),
                label: "⌦",
                userKeyEquivalent: u(0xF728),
                aliases: ["⌦"],
                searchTerms: ["forward delete", "fwd delete", "delete", "del", "⌦"],
                ascii: 65535,
                impliesFunction: true
            ),
            SpecialKey(
                keyCode: UInt16(kVK_Home),
                label: "↖",
                userKeyEquivalent: u(0xF729),
                aliases: ["↖"],
                searchTerms: ["home", "↖"],
                ascii: 65535,
                impliesFunction: true
            ),
            SpecialKey(
                keyCode: UInt16(kVK_End),
                label: "↘",
                userKeyEquivalent: u(0xF72B),
                aliases: ["↘"],
                searchTerms: ["end", "↘"],
                ascii: 65535,
                impliesFunction: true
            ),
            SpecialKey(
                keyCode: UInt16(kVK_PageUp),
                label: "⇞",
                userKeyEquivalent: u(0xF72C),
                aliases: ["⇞"],
                searchTerms: ["page up", "pageup", "pgup", "pg up", "⇞"],
                ascii: 65535,
                impliesFunction: true
            ),
            SpecialKey(
                keyCode: UInt16(kVK_PageDown),
                label: "⇟",
                userKeyEquivalent: u(0xF72D),
                aliases: ["⇟"],
                searchTerms: ["page down", "pagedown", "pgdn", "pg down", "⇟"],
                ascii: 65535,
                impliesFunction: true
            ),
            SpecialKey(
                keyCode: UInt16(kVK_LeftArrow),
                label: "←",
                userKeyEquivalent: u(0xF702),
                aliases: ["←"],
                searchTerms: ["left", "left arrow", "arrow", "←"],
                ascii: 65535,
                impliesFunction: true
            ),
            SpecialKey(
                keyCode: UInt16(kVK_RightArrow),
                label: "→",
                userKeyEquivalent: u(0xF703),
                aliases: ["→"],
                searchTerms: ["right", "right arrow", "arrow", "→"],
                ascii: 65535,
                impliesFunction: true
            ),
            SpecialKey(
                keyCode: UInt16(kVK_DownArrow),
                label: "↓",
                userKeyEquivalent: u(0xF701),
                aliases: ["↓"],
                searchTerms: ["down", "down arrow", "arrow", "↓"],
                ascii: 65535,
                impliesFunction: true
            ),
            SpecialKey(
                keyCode: UInt16(kVK_UpArrow),
                label: "↑",
                userKeyEquivalent: u(0xF700),
                aliases: ["↑"],
                searchTerms: ["up", "up arrow", "arrow", "↑"],
                ascii: 65535,
                impliesFunction: true
            ),
            SpecialKey(
                keyCode: UInt16(kVK_Help),
                label: "Help",
                userKeyEquivalent: u(0xF746),
                aliases: [],
                searchTerms: ["help"],
                ascii: 65535,
                impliesFunction: true
            ),
            SpecialKey(
                keyCode: UInt16(kVK_ANSI_KeypadEnter),
                label: "⌤",
                userKeyEquivalent: u(0x03),
                aliases: ["⌤"],
                searchTerms: ["keypad enter", "numpad enter", "num enter", "enter", "⌤"],
                ascii: 65535,
                impliesFunction: false,
                impliesNumericPad: true
            ),
            SpecialKey(
                keyCode: UInt16(kVK_ANSI_KeypadClear),
                label: "⌧",
                userKeyEquivalent: nil,
                aliases: [],
                searchTerms: ["clear", "keypad clear", "numpad clear", "⌧"],
                ascii: 65535,
                impliesFunction: false,
                impliesNumericPad: true
            ),
            SpecialKey(
                keyCode: UInt16(kVK_JIS_Eisu),
                label: "Eisu",
                userKeyEquivalent: nil,
                aliases: ["英数"],
                searchTerms: ["eisu", "英数"],
                ascii: 65535,
                impliesFunction: false
            ),
            SpecialKey(
                keyCode: UInt16(kVK_JIS_Kana),
                label: "Kana",
                userKeyEquivalent: nil,
                aliases: ["かな"],
                searchTerms: ["kana", "かな"],
                ascii: 65535,
                impliesFunction: false
            ),
        ]
        let fKeys: [Int] = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        for (i, code) in fKeys.enumerated() {
            keys.append(SpecialKey(
                keyCode: UInt16(code),
                label: "F\(i + 1)",
                userKeyEquivalent: fn(i),
                aliases: [],
                searchTerms: ["f\(i + 1)"],
                ascii: 65535,
                impliesFunction: true
            ))
        }
        for (code, ch) in keypadDefinitions {
            keys.append(SpecialKey(
                keyCode: UInt16(code),
                label: "Num\(ch)",
                userKeyEquivalent: nil,
                aliases: [],
                searchTerms: ["num\(ch)", "num \(ch)", "keypad \(ch)", "numpad \(ch)"],
                ascii: 65535,
                impliesFunction: false,
                impliesNumericPad: true
            ))
        }
        return keys
    }()

    static let byKeyCode: [UInt16: SpecialKey] = Dictionary(uniqueKeysWithValues: all.map { ($0.keyCode, $0) })

    static let keypadByChar: [String: SpecialKey] = {
        var map: [String: SpecialKey] = [:]
        for (code, ch) in keypadDefinitions {
            if let special = byKeyCode[UInt16(code)] {
                map[ch] = special
            }
        }
        return map
    }()

    static let keypadCharByKeyCode: [UInt16: String] = Dictionary(
        uniqueKeysWithValues: keypadDefinitions.map { (UInt16($0.code), $0.char) }
    )

    static let byUserKeyEquivalent: [String: SpecialKey] = {
        var map: [String: SpecialKey] = [:]
        for key in all {
            if let v = key.userKeyEquivalent { map[v] = key }
            for a in key.aliases where map[a] == nil { map[a] = key }
        }
        return map
    }()

    /// F1–F20: the only keys that make sense as global hotkeys without a modifier.
    static func isFunctionKey(_ keyCode: UInt16) -> Bool {
        guard let label = byKeyCode[keyCode]?.label, label.hasPrefix("F") else { return false }
        return Int(label.dropFirst()) != nil
    }
}

/// Maps virtual key codes to the characters they produce in a keyboard layout.
struct KeyboardLayout: Sendable {
    let charsByKeyCode: [UInt16: String]
    let keyCodesByChar: [String: UInt16]
    let shiftedCharsByKeyCode: [UInt16: String]
    let shiftedKeyCodesByChar: [String: UInt16]

    init(charsByKeyCode: [UInt16: String], shiftedCharsByKeyCode: [UInt16: String] = [:]) {
        self.charsByKeyCode = charsByKeyCode
        self.shiftedCharsByKeyCode = shiftedCharsByKeyCode
        self.keyCodesByChar = Self.buildReverseMap(charsByKeyCode)
        self.shiftedKeyCodesByChar = Self.buildReverseMap(shiftedCharsByKeyCode)
    }

    private static func buildReverseMap(_ map: [UInt16: String]) -> [String: UInt16] {
        var reverse: [String: UInt16] = [:]
        for code in map.keys.sorted() {
            guard let ch = map[code], reverse[ch] == nil else { continue }
            reverse[ch] = code
        }
        return reverse
    }

    func character(for keyCode: UInt16) -> String? { charsByKeyCode[keyCode] }
    func keyCode(for character: String) -> UInt16? { keyCodesByChar[character.lowercased()] }
    func shiftedKeyCode(for character: String) -> UInt16? {
        shiftedKeyCodesByChar[character] ?? shiftedKeyCodesByChar[character.lowercased()]
    }

    /// Fallback layout (US ANSI) used in tests and when the current layout cannot be read.
    static let usANSI: KeyboardLayout = {
        let table: [Int: String] = [
            kVK_ANSI_A: "a", kVK_ANSI_S: "s", kVK_ANSI_D: "d", kVK_ANSI_F: "f", kVK_ANSI_H: "h", kVK_ANSI_G: "g",
            kVK_ANSI_Z: "z", kVK_ANSI_X: "x", kVK_ANSI_C: "c", kVK_ANSI_V: "v", kVK_ANSI_B: "b", kVK_ANSI_Q: "q",
            kVK_ANSI_W: "w", kVK_ANSI_E: "e", kVK_ANSI_R: "r", kVK_ANSI_Y: "y", kVK_ANSI_T: "t", kVK_ANSI_1: "1",
            kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4", kVK_ANSI_6: "6", kVK_ANSI_5: "5", kVK_ANSI_Equal: "=",
            kVK_ANSI_9: "9", kVK_ANSI_7: "7", kVK_ANSI_Minus: "-", kVK_ANSI_8: "8", kVK_ANSI_0: "0",
            kVK_ANSI_RightBracket: "]", kVK_ANSI_O: "o", kVK_ANSI_U: "u", kVK_ANSI_LeftBracket: "[", kVK_ANSI_I: "i",
            kVK_ANSI_P: "p", kVK_ANSI_L: "l", kVK_ANSI_J: "j", kVK_ANSI_Quote: "'", kVK_ANSI_K: "k",
            kVK_ANSI_Semicolon: ";", kVK_ANSI_Backslash: "\\", kVK_ANSI_Comma: ",", kVK_ANSI_Slash: "/",
            kVK_ANSI_N: "n", kVK_ANSI_M: "m", kVK_ANSI_Period: ".", kVK_ANSI_Grave: "`",
        ]
        let shiftedTable: [Int: String] = [
            kVK_ANSI_1: "!", kVK_ANSI_2: "@", kVK_ANSI_3: "#", kVK_ANSI_4: "$", kVK_ANSI_5: "%",
            kVK_ANSI_6: "^", kVK_ANSI_7: "&", kVK_ANSI_8: "*", kVK_ANSI_9: "(", kVK_ANSI_0: ")",
            kVK_ANSI_Minus: "_", kVK_ANSI_Equal: "+",
            kVK_ANSI_LeftBracket: "{", kVK_ANSI_RightBracket: "}", kVK_ANSI_Backslash: "|",
            kVK_ANSI_Semicolon: ":", kVK_ANSI_Quote: "\"",
            kVK_ANSI_Comma: "<", kVK_ANSI_Period: ">", kVK_ANSI_Slash: "?",
            kVK_ANSI_Grave: "~",
        ]
        return KeyboardLayout(
            charsByKeyCode: Dictionary(uniqueKeysWithValues: table.map { (UInt16($0.key), $0.value) }),
            shiftedCharsByKeyCode: Dictionary(uniqueKeysWithValues: shiftedTable.map { (UInt16($0.key), $0.value) })
        )
    }()

    /// The layout currently selected by the user. Must be read on the main thread (TIS requirement).
    @MainActor static var shared: KeyboardLayout = .current()

    @MainActor static func refreshShared() { shared = .current() }

    private static func translateKey(
        base: UnsafePointer<UCKeyboardLayout>,
        keyCode: UInt16,
        modifierKeyState: UInt32,
        kbdType: UInt32
    ) -> String? {
        var deadKeyState: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = UCKeyTranslate(base, keyCode, UInt16(kUCKeyActionDisplay), modifierKeyState, kbdType,
                                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeyState,
                                    chars.count, &length, &chars)
        guard status == noErr, length > 0 else { return nil }
        let s = String(utf16CodeUnits: chars, count: length)
        guard let scalar = s.unicodeScalars.first, !CharacterSet.controlCharacters.contains(scalar),
              !s.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return s
    }

    @MainActor static func current() -> KeyboardLayout {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return .usANSI
        }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var table: [UInt16: String] = [:]
        var shiftedTable: [UInt16: String] = [:]
        let kbdType = UInt32(LMGetKbdType())
        let shiftModifierState = UInt32((shiftKey >> 8) & 0xFF)
        data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            for code in UInt16(0)..<UInt16(128) where SpecialKeys.byKeyCode[code] == nil {
                if let unshifted = translateKey(base: base, keyCode: code, modifierKeyState: 0, kbdType: kbdType) {
                    table[code] = unshifted.lowercased()
                }
                if let shifted = translateKey(base: base, keyCode: code, modifierKeyState: shiftModifierState, kbdType: kbdType) {
                    shiftedTable[code] = shifted
                }
            }
        }
        return table.isEmpty ? .usANSI : KeyboardLayout(charsByKeyCode: table, shiftedCharsByKeyCode: shiftedTable)
    }
}
