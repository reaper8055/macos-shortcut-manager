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

enum ProfileCodec {
    /// Maximum encoded JSON payload size accepted when decoding a profile (5 MB).
    static let maxProfileBytes = 5 * 1024 * 1024
    static let maxFileBytes = maxProfileBytes
    /// Maximum total shortcut entries across all sections accepted in a profile.
    static let maxTotalEntries = 10_000
    static let maxSystemNameLength = 512

    enum CodecError: LocalizedError {
        case unsupportedVersion(Int)
        case invalidSystemEntry(String)
        case invalidAppMenuEntry(String)
        case invalidCustomHotkey(String)
        case unreadableFile(String)
        case fileTooLarge(bytes: Int, maxBytes: Int)
        case tooManyEntries(count: Int, maxCount: Int)

        var errorDescription: String? {
            switch self {
            case .unsupportedVersion(let v):
                "This profile has an unsupported version (format v\(v))."
            case .invalidSystemEntry(let reason):
                "This profile contains an invalid system shortcut entry: \(reason)"
            case .invalidAppMenuEntry(let reason):
                "This profile contains an invalid app menu shortcut entry: \(reason)"
            case .invalidCustomHotkey(let reason):
                "This profile contains an invalid custom hotkey entry: \(reason)"
            case .unreadableFile(let reason):
                reason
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

    static func decode(fileURL: URL) throws -> ShortcutProfile {
        let data: Data
        do {
            data = try SecureFileIO.readDataNoFollow(at: fileURL, maxBytes: Self.maxFileBytes)
        } catch let error as SecureFileError {
            switch error {
            case .fileTooLarge(_, let bytes, let maxBytes):
                throw CodecError.fileTooLarge(bytes: bytes, maxBytes: maxBytes)
            case .symlinkNotAllowed, .notDirectory, .notRegularFile, .untrustedOwner:
                throw CodecError.unreadableFile(error.localizedDescription)
            }
        }
        return try decode(data)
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
        for item in profile.system ?? [] {
            try validateSystemItem(item)
        }
        for item in profile.appMenus ?? [] {
            try validateAppMenuItem(item)
        }
        for hotkey in profile.custom ?? [] {
            do {
                try hotkey.validate()
            } catch {
                throw CodecError.invalidCustomHotkey(error.localizedDescription)
            }
        }
        return profile
    }

    private static func validateSystemItem(_ item: ShortcutProfile.SystemItem) throws {
        guard let name = item.name else { return }
        guard name.count <= maxSystemNameLength else {
            throw CodecError.invalidSystemEntry("system shortcut name exceeds maximum length.")
        }
        guard name.unicodeScalars.allSatisfy({
            !CharacterSet.controlCharacters.contains($0)
                && !CharacterSet.newlines.contains($0)
                && !MenuShortcutValidator.isBidiControlScalar($0)
        }) else {
            throw CodecError.invalidSystemEntry("system shortcut name contains disallowed control or directional characters.")
        }
    }

    private static func validateAppMenuItem(_ item: ShortcutProfile.AppMenuItem) throws {
        do {
            _ = try MenuShortcutValidator.validateDomain(item.domain)
        } catch MenuShortcutValidator.DomainError.empty {
            throw CodecError.invalidAppMenuEntry("domain must not be empty.")
        } catch MenuShortcutValidator.DomainError.containsControlCharacters {
            throw CodecError.invalidAppMenuEntry("domain contains control characters or newlines.")
        } catch MenuShortcutValidator.DomainError.containsBidiCharacters {
            throw CodecError.invalidAppMenuEntry("domain contains directional formatting characters.")
        } catch MenuShortcutValidator.DomainError.invalidFormat {
            throw CodecError.invalidAppMenuEntry("domain format is invalid.")
        } catch MenuShortcutValidator.DomainError.protectedDomain(let domain) {
            throw CodecError.invalidAppMenuEntry("domain '\(domain)' is protected and cannot be imported.")
        } catch {
            throw CodecError.invalidAppMenuEntry("domain is invalid.")
        }

        do {
            _ = try MenuShortcutValidator.validateMenuTitle(item.menuTitle)
        } catch MenuShortcutValidator.MenuTitleError.empty {
            throw CodecError.invalidAppMenuEntry("menu title must not be empty.")
        } catch MenuShortcutValidator.MenuTitleError.containsNewlines {
            throw CodecError.invalidAppMenuEntry("menu title contains newlines.")
        } catch MenuShortcutValidator.MenuTitleError.containsControlCharacters {
            throw CodecError.invalidAppMenuEntry("menu title contains control characters.")
        } catch MenuShortcutValidator.MenuTitleError.containsBidiCharacters {
            throw CodecError.invalidAppMenuEntry("menu title contains directional formatting characters.")
        } catch MenuShortcutValidator.MenuTitleError.malformedNestedPath {
            throw CodecError.invalidAppMenuEntry("nested menu path is malformed.")
        } catch {
            throw CodecError.invalidAppMenuEntry("menu title is invalid.")
        }
    }
}
