import Foundation

/// What a custom hotkey does when pressed.
struct HotkeyAction: Codable, Hashable, Sendable {
    enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case launchApp, openURL, shellScript, appleScript, runShortcut
        var id: String { rawValue }

        var label: String {
            switch self {
            case .launchApp: "Launch App"
            case .openURL: "Open URL / File"
            case .shellScript: "Run Shell Script"
            case .appleScript: "Run AppleScript"
            case .runShortcut: "Run Shortcut (Shortcuts app)"
            }
        }

        var systemImage: String {
            switch self {
            case .launchApp: "app.badge"
            case .openURL: "link"
            case .shellScript: "terminal"
            case .appleScript: "applescript"
            case .runShortcut: "square.2.layers.3d"
            }
        }
    }

    var kind: Kind
    /// Bundle ID, URL string, script source or shortcut name depending on `kind`.
    var value: String

    var isExecutableScript: Bool {
        kind == .shellScript || kind == .appleScript || kind == .runShortcut
    }

    var summary: String {
        switch kind {
        case .launchApp: "Launch \(value)"
        case .openURL: "Open \(value)"
        case .shellScript: "Shell: \(value.split(separator: "\n").first.map(String.init) ?? "")"
        case .appleScript: "AppleScript: \(value.split(separator: "\n").first.map(String.init) ?? "")"
        case .runShortcut: "Shortcut: \(value)"
        }
    }
}

/// A user-defined global hotkey.
struct CustomHotkey: Codable, Hashable, Identifiable, Sendable {
    var id: UUID = UUID()
    var name: String
    var combo: KeyCombo?
    var action: HotkeyAction
    var isEnabled: Bool = true
}
