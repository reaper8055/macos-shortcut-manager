import Foundation

/// Human-readable names for com.apple.symbolichotkeys IDs.
/// IDs not listed here still appear in the app as "System hotkey #N".
struct SymbolicHotKeyInfo: Sendable {
    let id: Int
    let name: String
    let category: String
    /// macOS default parameters [ascii, keyCode, mask]; nil = no default key.
    let defaultParameters: [Int]?
    let defaultEnabled: Bool

    var defaultCombo: KeyCombo? { defaultParameters.flatMap(KeyCombo.init(symbolicParameters:)) }
}

enum SymbolicHotKeysCatalog {
    private static let ctrl = Modifiers.symbolicControl
    private static let opt = Modifiers.symbolicOption
    private static let shift = Modifiers.symbolicShift
    private static let cmd = Modifiers.symbolicCommand
    private static let fn = Modifiers.symbolicFunction

    private static func e(_ id: Int, _ name: String, _ cat: String, _ p: [Int]?, _ on: Bool = true) -> SymbolicHotKeyInfo {
        SymbolicHotKeyInfo(id: id, name: name, category: cat, defaultParameters: p, defaultEnabled: on)
    }

    static let all: [SymbolicHotKeyInfo] = {
        let kb = "Keyboard", acc = "Accessibility", shot = "Screenshots", mc = "Mission Control",
            input = "Input Sources", spot = "Spotlight", dock = "Launchpad & Dock", app = "App Shortcuts"
        var list: [SymbolicHotKeyInfo] = [
            e(12, "Turn keyboard access on or off", kb, [65535, 122, ctrl | fn]),
            e(7, "Move focus to the menu bar", kb, [65535, 120, ctrl | fn]),
            e(8, "Move focus to the Dock", kb, [65535, 99, ctrl | fn]),
            e(9, "Move focus to active or next window", kb, [65535, 118, ctrl | fn]),
            e(10, "Move focus to window toolbar", kb, [65535, 96, ctrl | fn]),
            e(11, "Move focus to floating window", kb, [65535, 97, ctrl | fn]),
            e(13, "Change the way Tab moves focus", kb, [65535, 98, ctrl | fn]),
            e(27, "Move focus to next window", kb, [96, 50, cmd]),
            e(57, "Move focus to status menus", kb, [65535, 100, ctrl | fn]),

            e(15, "Turn zoom on or off", acc, [56, 28, opt | cmd], false),
            e(17, "Zoom in", acc, [61, 24, opt | cmd], false),
            e(19, "Zoom out", acc, [45, 27, opt | cmd], false),
            e(23, "Turn image smoothing on or off", acc, [92, 42, opt | cmd], false),
            e(21, "Invert colors", acc, [56, 28, ctrl | opt | cmd], false),
            e(25, "Increase contrast", acc, [46, 47, ctrl | opt | cmd], false),
            e(26, "Decrease contrast", acc, [44, 43, ctrl | opt | cmd], false),
            e(59, "Turn VoiceOver on or off", acc, [65535, 96, cmd | fn]),
            e(162, "Show Accessibility controls", acc, [65535, 96, opt | cmd | fn]),

            e(28, "Save picture of screen as a file", shot, [51, 20, shift | cmd]),
            e(29, "Copy picture of screen to the clipboard", shot, [51, 20, ctrl | shift | cmd]),
            e(30, "Save picture of selected area as a file", shot, [52, 21, shift | cmd]),
            e(31, "Copy picture of selected area to the clipboard", shot, [52, 21, ctrl | shift | cmd]),
            e(184, "Screenshot and recording options", shot, [53, 23, shift | cmd]),

            e(32, "Mission Control", mc, [65535, 126, ctrl | fn]),
            e(33, "Application windows", mc, [65535, 125, ctrl | fn]),
            e(36, "Show Desktop", mc, [65535, 103, fn]),
            e(163, "Show Notification Center", mc, nil, false),
            e(175, "Turn Do Not Disturb on or off", mc, nil, false),
            e(79, "Move left a space", mc, [65535, 123, ctrl | fn]),
            e(80, "Move left a space (with ⇧)", mc, [65535, 123, ctrl | shift | fn]),
            e(81, "Move right a space", mc, [65535, 124, ctrl | fn]),
            e(82, "Move right a space (with ⇧)", mc, [65535, 124, ctrl | shift | fn]),

            e(60, "Select the previous input source", input, [32, 49, ctrl]),
            e(61, "Select next source in Input menu", input, [32, 49, ctrl | opt]),

            e(64, "Show Spotlight search", spot, [32, 49, cmd]),
            e(65, "Show Finder search window", spot, [32, 49, opt | cmd]),

            e(52, "Turn Dock hiding on or off", dock, [100, 2, opt | cmd]),
            e(160, "Show Launchpad", dock, nil, false),

            e(98, "Show Help menu", app, [47, 44, shift | cmd]),
        ]
        // Switch to Desktop 1–9: ⌃1 … ⌃9 (disabled by default).
        let digitKeyCodes = [18, 19, 20, 21, 23, 22, 26, 28, 25]
        for (i, code) in digitKeyCodes.enumerated() {
            list.append(e(118 + i, "Switch to Desktop \(i + 1)", mc, [49 + i, code, ctrl], false))
        }
        return list
    }()

    static let byID: [Int: SymbolicHotKeyInfo] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    static func name(for id: Int) -> String { byID[id]?.name ?? "System hotkey #\(id)" }
    static func category(for id: Int) -> String { byID[id]?.category ?? "Other" }
}
