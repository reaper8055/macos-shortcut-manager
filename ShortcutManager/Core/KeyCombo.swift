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
        // fn is implied for arrows / F-keys / navigation keys; normalize it away so combos compare equal.
        if SpecialKeys.byKeyCode[keyCode]?.impliesFunction == true { mods.remove(.function) }
        self.modifiers = mods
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
        return !modifiers.subtracting([.shift, .function]).isEmpty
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
        } else if let ch = layout.character(for: keyCode), let scalar = ch.unicodeScalars.first,
                  ch.unicodeScalars.count == 1, scalar.isASCII {
            ascii = Int(scalar.value)
        }
        return [ascii, Int(keyCode), mask]
    }

    // MARK: NSUserKeyEquivalents  —  e.g. "@~k" = ⌥⌘K, "@$\u{F702}" = ⇧⌘←

    init?(userKeyEquivalent string: String, layout: KeyboardLayout) {
        guard let last = string.last else { return nil }
        var mods: Modifiers = []
        for ch in string.dropLast() {
            switch ch {
            case "@": mods.insert(.command)
            case "~": mods.insert(.option)
            case "^": mods.insert(.control)
            case "$": mods.insert(.shift)
            case "#": break // "#" = numeric keypad flag; ignored
            default: return nil
            }
        }
        let key = String(last)
        if let special = SpecialKeys.byUserKeyEquivalent[key] {
            self.init(keyCode: special.keyCode, modifiers: mods)
            return
        }
        if key != key.lowercased() && key.lowercased() != key.uppercased() {
            mods.insert(.shift) // an uppercase letter implies ⇧
        }
        guard let code = layout.keyCode(for: key) else { return nil }
        self.init(keyCode: code, modifiers: mods)
    }

    func userKeyEquivalent(layout: KeyboardLayout) -> String? {
        let key: String
        if let special = SpecialKeys.byKeyCode[keyCode] {
            guard let v = special.userKeyEquivalent else { return nil }
            key = v
        } else if let ch = layout.character(for: keyCode) {
            key = ch.lowercased()
        } else {
            return nil
        }
        return modifiers.subtracting(.function).userKeyEquivalentPrefix + key
    }
}
