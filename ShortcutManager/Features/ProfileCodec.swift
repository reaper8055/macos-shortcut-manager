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

    /// True when the profile includes custom hotkeys that execute shell scripts or AppleScripts.
    var containsExecutableScripts: Bool {
        (custom ?? []).contains { $0.action.isExecutableScript }
    }
}

/// One line of the import preview.
struct ProfileChange: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable { case add = "Add", change = "Change", unchanged = "Unchanged" }
    let id = UUID()
    let kind: Kind
    let section: String
    let title: String
    let from: String?
    let to: String
    var details: String? = nil
}

enum ProfileCodec {
    enum CodecError: LocalizedError {
        case unsupportedVersion(Int)
        var errorDescription: String? {
            switch self {
            case .unsupportedVersion(let v): "This profile was made by a newer version of Shortcut Manager (format v\(v))."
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
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let profile = try decoder.decode(ShortcutProfile.self, from: data)
        guard profile.version <= ShortcutProfile.currentVersion else { throw CodecError.unsupportedVersion(profile.version) }
        return profile
    }
}
