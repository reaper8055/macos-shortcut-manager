import Foundation

/// Risk tier assigned to a custom hotkey action during profile import preview & planning.
enum ActionImportRisk: Equatable, Hashable, Sendable {
    case blocked(reason: String)
    case executable
    case localFile
    case safe

    var isGuardedByPolicy: Bool {
        switch self {
        case .executable, .localFile: true
        case .blocked, .safe: false
        }
    }

    var sortPriority: Int {
        switch self {
        case .blocked: 0
        case .executable: 1
        case .localFile: 2
        case .safe: 3
        }
    }

    var isBlocked: Bool {
        if case .blocked = self { return true }
        return false
    }
}

/// How guarded imported custom hotkeys (scripts, Shortcuts, and safe local files) are handled on import.
enum ScriptImportPolicy: String, CaseIterable, Identifiable, Hashable, Sendable {
    case disableGuarded
    case skipGuarded
    case allowGuarded

    static let `default`: ScriptImportPolicy = .disableGuarded

    var id: String { rawValue }

    var title: String {
        switch self {
        case .disableGuarded: "Import Disabled (Recommended)"
        case .skipGuarded: "Skip Guarded Actions"
        case .allowGuarded: "Import & Enable Immediately"
        }
    }

    var shortDescription: String {
        switch self {
        case .disableGuarded:
            "Scripts, Shortcuts, and local file actions are imported disabled so you can review them safely."
        case .skipGuarded:
            "Scripts, Shortcuts, and local file actions are skipped and existing ones are not overwritten."
        case .allowGuarded:
            "Scripts, Shortcuts, and local file actions keep their enabled state from the profile."
        }
    }
}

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

    /// Switches to `newKind`, stashing the current value so toggling back restores it, and seeding the
    /// new kind from its stashed draft or a sensible default.
    mutating func switchKind(
        to newKind: Kind,
        draftValuesByKind: inout [Kind: String],
        installedApps: [AppInfo],
        shortcutsList: [String]
    ) {
        let oldKind = kind
        guard oldKind != newKind else { return }
        draftValuesByKind[oldKind] = value
        kind = newKind
        value = draftValuesByKind[newKind] ?? Self.defaultValue(
            for: newKind,
            installedApps: installedApps,
            shortcutsList: shortcutsList
        )
    }

    /// Initial value for a freshly selected action kind.
    static func defaultValue(
        for kind: Kind,
        installedApps: [AppInfo],
        shortcutsList: [String]
    ) -> String {
        switch kind {
        case .launchApp:
            installedApps.first?.bundleID ?? "com.apple.finder"
        case .openURL, .shellScript, .appleScript:
            ""
        case .runShortcut:
            shortcutsList.first ?? ""
        }
    }

    var isExecutableScript: Bool {
        switch kind {
        case .shellScript, .appleScript, .runShortcut:
            return true
        case .openURL, .launchApp:
            return false
        }
    }

    var isMultiLine: Bool {
        value.unicodeScalars.contains { CharacterSet.newlines.contains($0) }
    }

    static let maxSingleLineValueLength = 4_096
    static let maxScriptValueLength = 65_536

    enum ValidationError: LocalizedError, Equatable, Sendable {
        case emptyValue
        case valueTooLong(Int, maxLength: Int)
        case invalidCharacters
        case invalidBundleIdentifier

        var errorDescription: String? {
            switch self {
            case .emptyValue:
                "Action value must not be empty."
            case .valueTooLong(let count, let maxLength):
                "Action value is too long (\(count) characters; maximum allowed is \(maxLength))."
            case .invalidCharacters:
                "Action value contains disallowed control or directional formatting characters."
            case .invalidBundleIdentifier:
                "Application bundle identifier must not contain spaces, path separators, or '..'."
            }
        }
    }

    func validate() throws {
        let allowsNewlinesAndTabs = (kind == .shellScript || kind == .appleScript)
        for scalar in value.unicodeScalars {
            if scalar.value == 0 || MenuShortcutValidator.isBidiControlScalar(scalar) {
                throw ValidationError.invalidCharacters
            }
            if allowsNewlinesAndTabs {
                if (CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar)),
                   scalar.value != 0x0A && scalar.value != 0x0D && scalar.value != 0x09 {
                    throw ValidationError.invalidCharacters
                }
            } else if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) {
                throw ValidationError.invalidCharacters
            }
        }

        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ValidationError.emptyValue
        }

        let maxLength = allowsNewlinesAndTabs ? Self.maxScriptValueLength : Self.maxSingleLineValueLength
        guard value.count <= maxLength else {
            throw ValidationError.valueTooLong(value.count, maxLength: maxLength)
        }

        if kind == .launchApp {
            if trimmed.contains("/")
                || trimmed.contains("\\")
                || trimmed.contains("..")
                || trimmed.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) }) {
                throw ValidationError.invalidBundleIdentifier
            }
        }
    }

    var isValidForSave: Bool {
        (try? validate()) != nil
    }

    func importRisk(
        validateOpenURL: (String) -> ActionRunner.URLValidationResult = ActionRunner.validateOpenURL
    ) -> ActionImportRisk {
        do {
            try validate()
        } catch {
            return .blocked(reason: error.localizedDescription)
        }
        switch kind {
        case .shellScript, .appleScript, .runShortcut:
            return .executable
        case .launchApp:
            return .safe
        case .openURL:
            switch validateOpenURL(value) {
            case .success(let url):
                return url.isFileURL ? .localFile : .safe
            case .failure(let reason):
                return .blocked(reason: reason)
            }
        }
    }

    static func isWebURL(_ value: String) -> Bool {
        guard value.unicodeScalars.allSatisfy({
            !CharacterSet.controlCharacters.contains($0)
                && !CharacterSet.newlines.contains($0)
                && !MenuShortcutValidator.isBidiControlScalar($0)
        }) else {
            return false
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host, !host.isEmpty else {
            return false
        }
        return true
    }

    private var firstLine: String {
        guard let slice = value.unicodeScalars.split(whereSeparator: { CharacterSet.newlines.contains($0) }).first else {
            return ""
        }
        return String(String.UnicodeScalarView(slice))
    }

    var summary: String {
        displaySummary(appName: { $0 })
    }

    func displaySummary(appName: (String) -> String) -> String {
        switch kind {
        case .launchApp:
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolved = appName(trimmed)
            if !resolved.isEmpty && resolved != trimmed {
                return "Launch \(resolved) (\(trimmed))"
            }
            return "Launch \(value)"
        case .openURL:
            return "Open \(firstLine)"
        case .shellScript:
            return "Shell: \(firstLine)"
        case .appleScript:
            return "AppleScript: \(firstLine)"
        case .runShortcut:
            return "Shortcut: \(firstLine)"
        }
    }

    var fullDetails: String {
        displayFullDetails(appName: { $0 })
    }

    func displayFullDetails(appName: (String) -> String) -> String {
        switch kind {
        case .launchApp:
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolved = appName(trimmed)
            if !resolved.isEmpty && resolved != trimmed {
                return "Launch App: \(resolved) (\(trimmed))"
            }
            return "Launch App: \(value)"
        case .openURL:
            return "Open URL / File: \(value)"
        case .shellScript:
            return "Shell Script:\n\(value)"
        case .appleScript:
            return "AppleScript:\n\(value)"
        case .runShortcut:
            return "Run Shortcut: \(value)"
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

    /// Blank draft used by the "New Custom Hotkey" sheet: no name, no combo, launches Terminal.
    static var newDraft: CustomHotkey {
        CustomHotkey(
            name: "",
            combo: nil,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
        )
    }

    /// Name shown in headers and dialogs, falling back to "Untitled Hotkey" when blank.
    var displayName: String {
        name.isEmpty ? "Untitled Hotkey" : name
    }
}
