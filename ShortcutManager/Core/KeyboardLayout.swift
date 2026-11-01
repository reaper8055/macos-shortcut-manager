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
    /// ASCII value stored in symbolichotkeys parameters (65535 = none).
    let ascii: Int
    /// macOS sets the secondary-fn flag for these keys in symbolichotkeys; we treat it as implied.
    let impliesFunction: Bool
}

enum SpecialKeys {
    private static func fn(_ offset: Int) -> String { u(0xF704 + offset) }
    private static func u(_ v: Int) -> String { UnicodeScalar(v).map(String.init) ?? "" }

    static let all: [SpecialKey] = {
        var keys: [SpecialKey] = [
            SpecialKey(keyCode: UInt16(kVK_Return), label: "↩", userKeyEquivalent: "\r", aliases: ["↩", "\n"], ascii: 65535, impliesFunction: false),
            SpecialKey(keyCode: UInt16(kVK_Tab), label: "⇥", userKeyEquivalent: "\t", aliases: ["⇥"], ascii: 65535, impliesFunction: false),
            SpecialKey(keyCode: UInt16(kVK_Space), label: "Space", userKeyEquivalent: " ", aliases: ["␣"], ascii: 32, impliesFunction: false),
            SpecialKey(keyCode: UInt16(kVK_Delete), label: "⌫", userKeyEquivalent: u(0x08), aliases: ["⌫", u(0x7F)], ascii: 65535, impliesFunction: false),
            SpecialKey(keyCode: UInt16(kVK_Escape), label: "⎋", userKeyEquivalent: "⎋", aliases: [u(0x1B)], ascii: 65535, impliesFunction: false),
            SpecialKey(keyCode: UInt16(kVK_ForwardDelete), label: "⌦", userKeyEquivalent: u(0xF728), aliases: ["⌦"], ascii: 65535, impliesFunction: true),
            SpecialKey(keyCode: UInt16(kVK_Home), label: "↖", userKeyEquivalent: u(0xF729), aliases: ["↖"], ascii: 65535, impliesFunction: true),
            SpecialKey(keyCode: UInt16(kVK_End), label: "↘", userKeyEquivalent: u(0xF72B), aliases: ["↘"], ascii: 65535, impliesFunction: true),
            SpecialKey(keyCode: UInt16(kVK_PageUp), label: "⇞", userKeyEquivalent: u(0xF72C), aliases: ["⇞"], ascii: 65535, impliesFunction: true),
            SpecialKey(keyCode: UInt16(kVK_PageDown), label: "⇟", userKeyEquivalent: u(0xF72D), aliases: ["⇟"], ascii: 65535, impliesFunction: true),
            SpecialKey(keyCode: UInt16(kVK_LeftArrow), label: "←", userKeyEquivalent: u(0xF702), aliases: ["←"], ascii: 65535, impliesFunction: true),
            SpecialKey(keyCode: UInt16(kVK_RightArrow), label: "→", userKeyEquivalent: u(0xF703), aliases: ["→"], ascii: 65535, impliesFunction: true),
            SpecialKey(keyCode: UInt16(kVK_DownArrow), label: "↓", userKeyEquivalent: u(0xF701), aliases: ["↓"], ascii: 65535, impliesFunction: true),
            SpecialKey(keyCode: UInt16(kVK_UpArrow), label: "↑", userKeyEquivalent: u(0xF700), aliases: ["↑"], ascii: 65535, impliesFunction: true),
            SpecialKey(keyCode: UInt16(kVK_Help), label: "Help", userKeyEquivalent: u(0xF746), aliases: [], ascii: 65535, impliesFunction: true),
            SpecialKey(keyCode: UInt16(kVK_ANSI_KeypadEnter), label: "⌤", userKeyEquivalent: u(0x03), aliases: ["⌤"], ascii: 65535, impliesFunction: false),
            SpecialKey(keyCode: UInt16(kVK_ANSI_KeypadClear), label: "⌧", userKeyEquivalent: nil, aliases: [], ascii: 65535, impliesFunction: false),
        ]
        let fKeys: [Int] = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        for (i, code) in fKeys.enumerated() {
            keys.append(SpecialKey(keyCode: UInt16(code), label: "F\(i + 1)", userKeyEquivalent: fn(i),
                                   aliases: [], ascii: 65535, impliesFunction: true))
        }
        let keypad: [(Int, String)] = [
            (kVK_ANSI_Keypad0, "0"), (kVK_ANSI_Keypad1, "1"), (kVK_ANSI_Keypad2, "2"), (kVK_ANSI_Keypad3, "3"),
            (kVK_ANSI_Keypad4, "4"), (kVK_ANSI_Keypad5, "5"), (kVK_ANSI_Keypad6, "6"), (kVK_ANSI_Keypad7, "7"),
            (kVK_ANSI_Keypad8, "8"), (kVK_ANSI_Keypad9, "9"), (kVK_ANSI_KeypadDecimal, "."),
            (kVK_ANSI_KeypadMultiply, "*"), (kVK_ANSI_KeypadPlus, "+"), (kVK_ANSI_KeypadDivide, "/"),
            (kVK_ANSI_KeypadMinus, "-"), (kVK_ANSI_KeypadEquals, "="),
        ]
        for (code, ch) in keypad {
            keys.append(SpecialKey(keyCode: UInt16(code), label: "Num\(ch)", userKeyEquivalent: nil,
                                   aliases: [], ascii: 65535, impliesFunction: false))
        }
        return keys
    }()

    static let byKeyCode: [UInt16: SpecialKey] = Dictionary(uniqueKeysWithValues: all.map { ($0.keyCode, $0) })

    static let byUserKeyEquivalent: [String: SpecialKey] = {
        var map: [String: SpecialKey] = [:]
        for key in all {
            if let v = key.userKeyEquivalent { map[v] = key }
            for a in key.aliases where map[a] == nil { map[a] = key }
            if map[key.label] == nil { map[key.label] = key }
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

    init(charsByKeyCode: [UInt16: String]) {
        self.charsByKeyCode = charsByKeyCode
        var reverse: [String: UInt16] = [:]
        for code in charsByKeyCode.keys.sorted() {
            guard let ch = charsByKeyCode[code], reverse[ch] == nil else { continue }
            reverse[ch] = code
        }
        keyCodesByChar = reverse
    }

    func character(for keyCode: UInt16) -> String? { charsByKeyCode[keyCode] }
    func keyCode(for character: String) -> UInt16? { keyCodesByChar[character.lowercased()] }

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
        return KeyboardLayout(charsByKeyCode: Dictionary(uniqueKeysWithValues: table.map { (UInt16($0.key), $0.value) }))
    }()

    /// The layout currently selected by the user. Must be read on the main thread (TIS requirement).
    @MainActor static var shared: KeyboardLayout = .current()

    @MainActor static func refreshShared() { shared = .current() }

    @MainActor static func current() -> KeyboardLayout {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return .usANSI
        }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var table: [UInt16: String] = [:]
        let kbdType = UInt32(LMGetKbdType())
        data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            for code in UInt16(0)..<UInt16(128) where SpecialKeys.byKeyCode[code] == nil {
                var deadKeyState: UInt32 = 0
                var length = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(base, code, UInt16(kUCKeyActionDisplay), 0, kbdType,
                                            OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeyState,
                                            chars.count, &length, &chars)
                guard status == noErr, length > 0 else { continue }
                let s = String(utf16CodeUnits: chars, count: length)
                guard let scalar = s.unicodeScalars.first, !CharacterSet.controlCharacters.contains(scalar),
                      !s.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                table[code] = s.lowercased()
            }
        }
        return table.isEmpty ? .usANSI : KeyboardLayout(charsByKeyCode: table)
    }
}
