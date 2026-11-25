import AppKit
import Carbon.HIToolbox

/// Modifier keys, normalized across every encoding macOS uses for shortcuts.
struct Modifiers: OptionSet, Hashable, Codable, Sendable {
    let rawValue: Int
    init(rawValue: Int) { self.rawValue = rawValue }

    static let control    = Modifiers(rawValue: 1 << 0)
    static let option     = Modifiers(rawValue: 1 << 1)
    static let shift      = Modifiers(rawValue: 1 << 2)
    static let command    = Modifiers(rawValue: 1 << 3)
    static let function   = Modifiers(rawValue: 1 << 4)
    static let numericPad = Modifiers(rawValue: 1 << 5)

    /// Apple's canonical display order: fn ⌃ ⌥ ⇧ ⌘
    var symbolList: [String] {
        var list: [String] = []
        if contains(.function) { list.append("fn") }
        if contains(.control) { list.append("⌃") }
        if contains(.option) { list.append("⌥") }
        if contains(.shift) { list.append("⇧") }
        if contains(.command) { list.append("⌘") }
        return list
    }

    var symbols: String {
        symbolList.joined(separator: " ")
    }

    // MARK: NSEvent

    init(eventFlags flags: NSEvent.ModifierFlags) {
        var m: Modifiers = []
        if flags.contains(.control) { m.insert(.control) }
        if flags.contains(.option) { m.insert(.option) }
        if flags.contains(.shift) { m.insert(.shift) }
        if flags.contains(.command) { m.insert(.command) }
        if flags.contains(.function) { m.insert(.function) }
        self = m
    }

    var eventFlags: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if contains(.control) { f.insert(.control) }
        if contains(.option) { f.insert(.option) }
        if contains(.shift) { f.insert(.shift) }
        if contains(.command) { f.insert(.command) }
        if contains(.function) { f.insert(.function) }
        return f
    }

    // MARK: com.apple.symbolichotkeys (CGEventFlags bit values)

    static let symbolicShift    = 0x020000
    static let symbolicControl  = 0x040000
    static let symbolicOption   = 0x080000
    static let symbolicCommand  = 0x100000
    static let symbolicNumPad   = 0x200000
    static let symbolicFunction = 0x800000

    init(symbolicMask mask: Int) {
        var m: Modifiers = []
        if mask & Self.symbolicShift != 0 { m.insert(.shift) }
        if mask & Self.symbolicControl != 0 { m.insert(.control) }
        if mask & Self.symbolicOption != 0 { m.insert(.option) }
        if mask & Self.symbolicCommand != 0 { m.insert(.command) }
        if mask & Self.symbolicNumPad != 0 { m.insert(.numericPad) }
        if mask & Self.symbolicFunction != 0 { m.insert(.function) }
        self = m
    }

    var symbolicMask: Int {
        var mask = 0
        if contains(.shift) { mask |= Self.symbolicShift }
        if contains(.control) { mask |= Self.symbolicControl }
        if contains(.option) { mask |= Self.symbolicOption }
        if contains(.command) { mask |= Self.symbolicCommand }
        if contains(.numericPad) { mask |= Self.symbolicNumPad }
        if contains(.function) { mask |= Self.symbolicFunction }
        return mask
    }

    // MARK: Carbon RegisterEventHotKey

    var carbonFlags: UInt32 {
        var f: UInt32 = 0
        if contains(.command) { f |= UInt32(cmdKey) }
        if contains(.shift) { f |= UInt32(shiftKey) }
        if contains(.option) { f |= UInt32(optionKey) }
        if contains(.control) { f |= UInt32(controlKey) }
        return f
    }

    // MARK: Accessibility (kAXMenuItemCmdModifiersAttribute)

    /// AX encodes menu modifiers as: bit0 shift, bit1 option, bit2 control, bit3 "no command".
    init(axMenuModifiers value: Int) {
        var m: Modifiers = []
        if value & (1 << 0) != 0 { m.insert(.shift) }
        if value & (1 << 1) != 0 { m.insert(.option) }
        if value & (1 << 2) != 0 { m.insert(.control) }
        if value & (1 << 3) == 0 { m.insert(.command) }
        self = m
    }

    // MARK: NSUserKeyEquivalents prefix ("@" ⌘, "~" ⌥, "^" ⌃, "$" ⇧)

    var userKeyEquivalentPrefix: String {
        var s = ""
        if contains(.control) { s += "^" }
        if contains(.option) { s += "~" }
        if contains(.shift) { s += "$" }
        if contains(.command) { s += "@" }
        return s
    }
}
