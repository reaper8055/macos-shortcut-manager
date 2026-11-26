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
        switch kind {
        case .shellScript, .appleScript, .runShortcut:
            return true
        case .openURL:
            return !Self.isWebURL(value)
        case .launchApp:
            return false
        }
    }

    var requiresTrustConfirmation: Bool {
        isExecutableScript
    }

    var isMultiLine: Bool {
        value.contains("\n") || value.contains("\r")
    }

    var isValidForSave: Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func isWebURL(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host, !host.isEmpty else {
            return false
        }
        return true
    }

    var summary: String {
        switch kind {
        case .launchApp: "Launch \(value)"
        case .openURL: "Open \(value.split(separator: "\n").first.map(String.init) ?? "")"
        case .shellScript: "Shell: \(value.split(separator: "\n").first.map(String.init) ?? "")"
        case .appleScript: "AppleScript: \(value.split(separator: "\n").first.map(String.init) ?? "")"
        case .runShortcut: "Shortcut: \(value)"
        }
    }

    var fullDetails: String {
        switch kind {
        case .launchApp: "Launch App: \(value)"
        case .openURL: "Open URL / File: \(value)"
        case .shellScript: "Shell Script:\n\(value)"
        case .appleScript: "AppleScript:\n\(value)"
        case .runShortcut: "Run Shortcut: \(value)"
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

    var isValidForSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && action.isValidForSave
    }
}
