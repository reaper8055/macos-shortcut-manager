import Foundation

/// A key + modifiers. This is the common currency used by all shortcut sources,
/// which makes conflict detection a simple equality check.
struct KeyCombo: Hashable, Codable, Sendable {
    var keyCode: UInt16
    var modifiers: Modifiers

    /// Sentinel used by com.apple.symbolichotkeys for "no key".
    static let noKey = 65535

    init(keyCode: UInt16, modifiers: Modifiers) {
        self.keyCode = keyCode
        var mods = modifiers
        if let special = SpecialKeys.byKeyCode[keyCode] {
            // fn is implied for arrows / F-keys / navigation keys; numericPad is implied for keypad keys.
            if special.impliesFunction { mods.remove(.function) }
            if special.impliesNumericPad { mods.remove(.numericPad) }
        }
        self.modifiers = mods
    }

    init(from decoder: Decoder) throws {
        enum CodingKeys: String, CodingKey {
            case keyCode, modifiers
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let keyCode = try container.decode(UInt16.self, forKey: .keyCode)
        let modifiers = try container.decode(Modifiers.self, forKey: .modifiers)
        self.init(keyCode: keyCode, modifiers: modifiers)
    }

    // MARK: Display

    func keyName(layout: KeyboardLayout) -> String {
        if let special = SpecialKeys.byKeyCode[keyCode] { return special.label }
        if let ch = layout.character(for: keyCode) { return ch.uppercased() }
        return "Key\(keyCode)"
    }

    func display(layout: KeyboardLayout) -> String {
        (modifiers.symbolList + [keyName(layout: layout)]).joined(separator: " ")
    }

    @MainActor var displayString: String { display(layout: KeyboardLayout.shared) }

    /// Whether this combo is reasonable as a global hotkey (needs a modifier, except for F-keys).
    var isValidHotkey: Bool {
        if SpecialKeys.isFunctionKey(keyCode) { return true }
        return !modifiers.subtracting([.shift, .function, .numericPad]).isEmpty
    }

    // MARK: com.apple.symbolichotkeys  —  parameters = [ascii, keyCode, modifierMask]

    init?(symbolicParameters p: [Int]) {
        guard p.count >= 3, p[1] != Self.noKey, p[1] >= 0, p[1] < Int(UInt16.max) else { return nil }
        self.init(keyCode: UInt16(p[1]), modifiers: Modifiers(symbolicMask: p[2]))
    }

    func symbolicParameters(layout: KeyboardLayout) -> [Int] {
        var mask = modifiers.symbolicMask
        var ascii = Self.noKey
        if let special = SpecialKeys.byKeyCode[keyCode] {
            ascii = special.ascii
            if special.impliesFunction { mask |= Modifiers.symbolicFunction }
            if special.impliesNumericPad { mask |= Modifiers.symbolicNumPad }
        } else if let ch = layout.character(for: keyCode), let scalar = ch.unicodeScalars.first,
                  ch.unicodeScalars.count == 1, scalar.isASCII {
            ascii = Int(scalar.value)
        }
        return [ascii, Int(keyCode), mask]
    }

    // MARK: NSUserKeyEquivalents  —  e.g. "@~k" = ⌥⌘K, "@$\u{F702}" = ⇧⌘←

    /// Resolves a single menu key character (from `NSUserKeyEquivalents`, AX `kAXMenuItemCmdCharAttribute`, or `NSMenuItem.keyEquivalent`).
    init?(menuKey key: String, modifiers: Modifiers, layout: KeyboardLayout) {
        guard !key.isEmpty else { return nil }
        var mods = modifiers
        if let special = SpecialKeys.byUserKeyEquivalent[key] {
            self.init(keyCode: special.keyCode, modifiers: mods)
            return
        }
        if key != key.lowercased() && key.lowercased() != key.uppercased() {
            mods.insert(.shift) // an uppercase letter implies ⇧
        }
        if let code = layout.keyCode(for: key) {
            self.init(keyCode: code, modifiers: mods)
            return
        }
        if let shiftedCode = layout.shiftedKeyCode(for: key) {
            mods.insert(.shift)
            self.init(keyCode: shiftedCode, modifiers: mods)
            return
        }
        return nil
    }

    init?(userKeyEquivalent string: String, layout: KeyboardLayout) {
        guard !string.isEmpty else { return nil }
        let prefixChars: Set<Character> = ["@", "~", "^", "$", "#"]
        var mods: Modifiers = []
        var isNumericPad = false
        var index = string.startIndex

        while index < string.endIndex {
            let next = string.index(after: index)
            let ch = string[index]
            // Preserve a trailing modifier glyph as the key when preceded by at least one prefix (e.g. "@@").
            guard prefixChars.contains(ch), next < string.endIndex else { break }
            switch ch {
            case "@": mods.insert(.command)
            case "~": mods.insert(.option)
            case "^": mods.insert(.control)
            case "$": mods.insert(.shift)
            case "#": isNumericPad = true
            default: break
            }
            index = next
        }

        let key = String(string[index...])
        if key.count == 1, let ch = key.first, prefixChars.contains(ch), index == string.startIndex {
            return nil
        }

        if isNumericPad, let keypad = SpecialKeys.keypadByChar[key] {
            self.init(keyCode: keypad.keyCode, modifiers: mods)
            return
        }
        guard SpecialKeys.byUserKeyEquivalent[key] != nil || key.unicodeScalars.count == 1 else {
            return nil
        }
        self.init(menuKey: key, modifiers: mods, layout: layout)
    }

    func userKeyEquivalent(layout: KeyboardLayout) -> String? {
        let prefix = modifiers.subtracting([.function, .numericPad]).userKeyEquivalentPrefix
        if let keypadChar = SpecialKeys.keypadCharByKeyCode[keyCode] {
            return "#" + prefix + keypadChar
        }
        let key: String
        if let special = SpecialKeys.byKeyCode[keyCode] {
            guard let v = special.userKeyEquivalent else { return nil }
            key = v
        } else if let ch = layout.character(for: keyCode) {
            key = ch.lowercased()
        } else {
            return nil
        }
        return prefix + key
    }

    func isEncodableForAppMenu(layout: KeyboardLayout) -> Bool {
        userKeyEquivalent(layout: layout) != nil
    }
}
