import Foundation

/// Portable, versioned JSON description of a set of shortcuts.
struct ShortcutProfile: Codable, Equatable, Sendable {
    static let currentVersion = 1

    struct SystemItem: Codable, Hashable, Sendable {
        var id: Int
        var name: String?
        var enabled: Bool
        /// nil = no key assigned.
        var combo: KeyCombo?
    }

    struct AppMenuItem: Codable, Hashable, Sendable {
        /// Bundle ID or "NSGlobalDomain".
        var domain: String
        var menuTitle: String
        /// Raw NSUserKeyEquivalents value, e.g. "@~k".
        var keyEquivalent: String
    }

    var version: Int = currentVersion
    var exportedAt: Date = Date()
    var system: [SystemItem]?
    var appMenus: [AppMenuItem]?
    var custom: [CustomHotkey]?

    /// True when the profile includes custom hotkeys that run scripts, Shortcuts, or local/non-HTTP URLs.
    var containsExecutableScripts: Bool {
        (custom ?? []).contains { $0.action.isExecutableScript }
    }

    /// True when any custom hotkey contains multi-line content.
    var containsMultiLineScripts: Bool {
        (custom ?? []).contains { $0.action.isMultiLine }
    }

    /// True when any custom hotkey opens a local file or non-HTTP(S) URL.
    var containsNonWebURLs: Bool {
        (custom ?? []).contains { $0.action.kind == .openURL && !HotkeyAction.isWebURL($0.action.value) }
    }
}

/// One line of the import preview.
struct ProfileChange: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case add = "Add"
        case change = "Change"
        case unchanged = "Unchanged"
        case skipped = "Skipped"
    }
    let id = UUID()
    let kind: Kind
    let section: String
    let title: String
    let from: String?
    let to: String
    var details: String? = nil
    var fullDetails: String? = nil
    var warning: String? = nil
}

enum ProfileCodec {
    /// Maximum encoded JSON payload size accepted when decoding a profile (5 MB).
    static let maxProfileBytes = 5 * 1024 * 1024
    /// Maximum total shortcut entries across all sections accepted in a profile.
    static let maxTotalEntries = 10_000

    enum CodecError: LocalizedError {
        case unsupportedVersion(Int)
        case invalidAppMenuEntry(String)
        case fileTooLarge(bytes: Int, maxBytes: Int)
        case tooManyEntries(count: Int, maxCount: Int)

        var errorDescription: String? {
            switch self {
            case .unsupportedVersion(let v):
                "This profile has an unsupported version (format v\(v))."
            case .invalidAppMenuEntry(let reason):
                "This profile contains an invalid app menu shortcut entry: \(reason)"
            case .fileTooLarge(let bytes, let maxBytes):
                "This profile is too large to import (\(bytes) bytes; maximum allowed is \(maxBytes) bytes)."
            case .tooManyEntries(let count, let maxCount):
                "This profile contains too many entries (\(count); maximum allowed is \(maxCount))."
            }
        }
    }

    static func encode(_ profile: ShortcutProfile) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(profile)
    }

    static func decode(_ data: Data) throws -> ShortcutProfile {
        guard data.count <= maxProfileBytes else {
            throw CodecError.fileTooLarge(bytes: data.count, maxBytes: maxProfileBytes)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let profile = try decoder.decode(ShortcutProfile.self, from: data)
        guard (1...ShortcutProfile.currentVersion).contains(profile.version) else {
            throw CodecError.unsupportedVersion(profile.version)
        }
        let totalEntries = (profile.system?.count ?? 0)
            + (profile.appMenus?.count ?? 0)
            + (profile.custom?.count ?? 0)
        guard totalEntries <= maxTotalEntries else {
            throw CodecError.tooManyEntries(count: totalEntries, maxCount: maxTotalEntries)
        }
        for item in profile.appMenus ?? [] {
            try validateAppMenuItem(item)
        }
        return profile
    }

    private static func validateAppMenuItem(_ item: ShortcutProfile.AppMenuItem) throws {
        let trimmedDomain = item.domain.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDomain.isEmpty else {
            throw CodecError.invalidAppMenuEntry("domain must not be empty.")
        }
        guard item.domain.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0) }) else {
            throw CodecError.invalidAppMenuEntry("domain contains control characters or newlines.")
        }
        guard !AppMenuShortcutsProvider.isProtectedDomain(trimmedDomain) else {
            throw CodecError.invalidAppMenuEntry("domain '\(trimmedDomain)' is protected and cannot be imported.")
        }

        let trimmedTitle = item.menuTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            throw CodecError.invalidAppMenuEntry("menu title must not be empty.")
        }
        let esc = UnicodeScalar(0x1B)!
        let hasValidNestedEsc = item.menuTitle.hasPrefix(AppMenuShortcutsProvider.pathSeparator)
        for scalar in item.menuTitle.unicodeScalars {
            if CharacterSet.newlines.contains(scalar) {
                throw CodecError.invalidAppMenuEntry("menu title contains newlines.")
            }
            if CharacterSet.controlCharacters.contains(scalar) {
                guard scalar == esc && hasValidNestedEsc else {
                    throw CodecError.invalidAppMenuEntry("menu title contains control characters.")
                }
            }
        }
        if hasValidNestedEsc {
            let parts = item.menuTitle.split(separator: Character(AppMenuShortcutsProvider.pathSeparator), omittingEmptySubsequences: false)
            // First element before leading ESC is empty; remaining path components must be non-empty.
            guard parts.count >= 2, parts.dropFirst().allSatisfy({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
                throw CodecError.invalidAppMenuEntry("nested menu path is malformed.")
            }
        }
    }
}
