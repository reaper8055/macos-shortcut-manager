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

    static let maxSingleLineValueLength = 4_096
    static let maxScriptValueLength = 65_536

    enum ValidationError: LocalizedError, Equatable, Sendable {
        case emptyValue
        case valueTooLong(Int, maxLength: Int)
        case invalidCharacters

        var errorDescription: String? {
            switch self {
            case .emptyValue:
                "Action value must not be empty."
            case .valueTooLong(let count, let maxLength):
                "Action value is too long (\(count) characters; maximum allowed is \(maxLength))."
            case .invalidCharacters:
                "Action value contains disallowed control or directional formatting characters."
            }
        }
    }

    func validate() throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ValidationError.emptyValue
        }
        let maxLength = (kind == .shellScript || kind == .appleScript) ? Self.maxScriptValueLength : Self.maxSingleLineValueLength
        guard value.count <= maxLength else {
            throw ValidationError.valueTooLong(value.count, maxLength: maxLength)
        }
        let allowsNewlinesAndTabs = (kind == .shellScript || kind == .appleScript)
        for scalar in value.unicodeScalars {
            if scalar.value == 0 || MenuShortcutValidator.isBidiControlScalar(scalar) {
                throw ValidationError.invalidCharacters
            }
            if allowsNewlinesAndTabs {
                if CharacterSet.controlCharacters.contains(scalar),
                   scalar.value != 0x0A && scalar.value != 0x0D && scalar.value != 0x09 {
                    throw ValidationError.invalidCharacters
                }
            } else if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) {
                throw ValidationError.invalidCharacters
            }
        }
    }

    var isValidForSave: Bool {
        (try? validate()) != nil
    }

    static func isWebURL(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.unicodeScalars.allSatisfy({
                  !CharacterSet.controlCharacters.contains($0)
                      && !CharacterSet.newlines.contains($0)
                      && !MenuShortcutValidator.isBidiControlScalar($0)
              }),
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
    static let maxNameLength = 256

    enum ValidationError: LocalizedError, Equatable, Sendable {
        case emptyName
        case nameTooLong(Int, maxLength: Int)
        case invalidNameCharacters

        var errorDescription: String? {
            switch self {
            case .emptyName:
                "Custom hotkey name must not be empty."
            case .nameTooLong(let count, let maxLength):
                "Custom hotkey name is too long (\(count) characters; maximum allowed is \(maxLength))."
            case .invalidNameCharacters:
                "Custom hotkey name contains disallowed control or directional formatting characters."
            }
        }
    }

    var id: UUID = UUID()
    var name: String
    var combo: KeyCombo?
    var action: HotkeyAction
    var isEnabled: Bool = true

    func validate() throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw ValidationError.emptyName
        }
        guard name.count <= Self.maxNameLength else {
            throw ValidationError.nameTooLong(name.count, maxLength: Self.maxNameLength)
        }
        guard name.unicodeScalars.allSatisfy({
            !CharacterSet.controlCharacters.contains($0)
                && !CharacterSet.newlines.contains($0)
                && !MenuShortcutValidator.isBidiControlScalar($0)
        }) else {
            throw ValidationError.invalidNameCharacters
        }
        try action.validate()
    }

    var isValidForSave: Bool {
        (try? validate()) != nil
    }
}
