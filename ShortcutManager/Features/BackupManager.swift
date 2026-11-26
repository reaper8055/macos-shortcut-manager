import Foundation

/// Classification of a snapshot for retention policy and UI badges.
enum BackupKind: String, Codable, Hashable, Sendable {
    case baseline
    case manual
    case automatic

    var label: String {
        switch self {
        case .baseline: "Original"
        case .manual: "Manual"
        case .automatic: "Automatic"
        }
    }

    static func infer(fromReason reason: String) -> BackupKind {
        if reason == BackupManager.initialBackupReason {
            return .baseline
        }
        if reason.hasPrefix("Before ") || reason == BackupManager.safetyBackupReason {
            return .automatic
        }
        return .manual
    }
}

/// A saved snapshot of every system preference this app can modify.
struct Backup: Identifiable, Hashable, Sendable {
    let url: URL
    let createdAt: Date
    let reason: String
    let kind: BackupKind
    var id: String { url.lastPathComponent }

    init(url: URL, createdAt: Date, reason: String, kind: BackupKind? = nil) {
        self.url = url
        self.createdAt = createdAt
        self.reason = reason
        self.kind = kind ?? BackupKind.infer(fromReason: reason)
    }
}

/// An unreadable or damaged snapshot directory found inside the backups folder.
struct CorruptedBackup: Identifiable, Hashable, Sendable {
    let url: URL
    let modifiedAt: Date?
    var id: String { url.lastPathComponent }
}

/// Unified entry returned when inspecting the backups directory.
enum BackupListEntry: Identifiable, Hashable, Sendable {
    case valid(Backup)
    case corrupted(CorruptedBackup)

    var id: String {
        switch self {
        case .valid(let backup): backup.id
        case .corrupted(let corrupted): corrupted.id
        }
    }

    var sortDate: Date {
        switch self {
        case .valid(let backup): backup.createdAt
        case .corrupted(let corrupted): corrupted.modifiedAt ?? .distantPast
        }
    }
}

/// Decoded and validated contents of a `backup.plist` file.
struct BackupPayload {
    let createdAt: Date
    let reason: String
    let kind: BackupKind
    let symbolicHotKeys: [String: Any]?
    let appMenus: [String: [String: String]]
    let customMenuApps: [String]?
    let customHotkeys: [CustomHotkey]?

    init(
        createdAt: Date,
        reason: String,
        kind: BackupKind? = nil,
        symbolicHotKeys: [String: Any]?,
        appMenus: [String: [String: String]],
        customMenuApps: [String]?,
        customHotkeys: [CustomHotkey]?
    ) {
        self.createdAt = createdAt
        self.reason = reason
        self.kind = kind ?? BackupKind.infer(fromReason: reason)
        self.symbolicHotKeys = symbolicHotKeys
        self.appMenus = appMenus
        self.customMenuApps = customMenuApps
        self.customHotkeys = customHotkeys
    }
}

/// Snapshots and restores com.apple.symbolichotkeys and every NSUserKeyEquivalents domain.
///
/// Stored as a property list (not JSON) so booleans vs. integers round-trip exactly.
/// Layout: `<directory>/<timestamp>/backup.plist`
struct BackupManager: Sendable {
    let directory: URL
    let symbolic: SymbolicHotKeysProvider
    let appMenus: AppMenuShortcutsProvider
    let customStorage: CustomHotkeyStorage?

    init(
        directory: URL,
        symbolic: SymbolicHotKeysProvider,
        appMenus: AppMenuShortcutsProvider,
        customStorage: CustomHotkeyStorage? = nil
    ) {
        self.directory = directory
        self.symbolic = symbolic
        self.appMenus = appMenus
        self.customStorage = customStorage
    }

    static var defaultDirectory: URL { CustomHotkeyStorage.defaultDirectory.appendingPathComponent("Backups", isDirectory: true) }
    static let fileName = "backup.plist"
    static let baselineMarkerFileName = ".baseline-recorded"

    static let initialBackupReason = "Original settings (before first change)"
    static let safetyBackupReason = "Safety snapshot (before change)"
    static let manualBackupReason = "Manual snapshot"
    static let maxAutomaticBackups = 20

    enum BackupError: LocalizedError {
        case unreadable(String)
        var errorDescription: String? {
            switch self { case .unreadable(let name): "Backup \(name) is damaged or unreadable." }
        }
    }

    private var baselineMarkerURL: URL {
        directory.appendingPathComponent(Self.baselineMarkerFileName, isDirectory: false)
    }

    private var hasBaselineMarker: Bool {
        (try? SecureFileIO.validateNoSymlinkComponents(at: baselineMarkerURL)) != nil
            && SecureFileIO.isRegularFileNoFollow(baselineMarkerURL)
    }

    private func recordBaselineMarker() throws {
        try SecureFileIO.writeDataAtomically(Data("1\n".utf8), to: baselineMarkerURL)
    }

    // MARK: Containment & Payload

    func validatedBackupDirectoryURL(forID id: String, url: URL) throws -> URL {
        guard !id.isEmpty,
              id != ".",
              id != "..",
              !id.contains("/"),
              !id.contains("\\"),
              !id.contains("\0"),
              url.lastPathComponent == id,
              url.standardizedFileURL.deletingLastPathComponent() == directory.standardizedFileURL else {
            throw BackupError.unreadable(id)
        }
        try SecureFileIO.validateNoSymlinkComponents(at: url)
        guard SecureFileIO.isRegularDirectoryNoFollow(url) else {
            throw BackupError.unreadable(id)
        }
        return url
    }

    func loadPayload(_ backup: Backup) throws -> BackupPayload {
        let folder = try validatedBackupDirectoryURL(forID: backup.id, url: backup.url)
        guard let payload = Self.readValidatedPlist(folder.appendingPathComponent(Self.fileName)) else {
            throw BackupError.unreadable(backup.id)
        }
        return payload
    }

    // MARK: Listing

    func ensureDirectory() throws {
        try SecureFileIO.ensureSecureDirectory(at: directory)
    }

    func listEntries() -> [BackupListEntry] {
        let fm = FileManager.default
        guard (try? SecureFileIO.validateNoSymlinkComponents(at: directory)) != nil,
              SecureFileIO.isRegularDirectoryNoFollow(directory),
              let items = try? fm.contentsOfDirectory(
                  at: directory,
                  includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey]
              ) else { return [] }

        return items.compactMap { item -> BackupListEntry? in
            let name = item.lastPathComponent
            guard !name.hasPrefix("."),
                  SecureFileIO.isRegularDirectoryNoFollow(item) else {
                return nil
            }
            let plistURL = item.appendingPathComponent(Self.fileName)
            if let payload = Self.readValidatedPlist(plistURL) {
                return .valid(Backup(
                    url: item,
                    createdAt: payload.createdAt,
                    reason: payload.reason,
                    kind: payload.kind
                ))
            }
            let values = try? item.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
            let modifiedAt = values?.contentModificationDate ?? values?.creationDate
            return .corrupted(CorruptedBackup(url: item, modifiedAt: modifiedAt))
        }
        .sorted { lhs, rhs in
            if lhs.sortDate != rhs.sortDate {
                return lhs.sortDate > rhs.sortDate
            }
            return lhs.id.compare(rhs.id, options: .numeric) == .orderedDescending
        }
    }

    func list() -> [Backup] {
        listEntries().compactMap { entry in
            if case .valid(let backup) = entry { return backup }
            return nil
        }
    }

    var hasAnyBackup: Bool {
        guard (try? SecureFileIO.validateNoSymlinkComponents(at: directory)) != nil,
              SecureFileIO.isRegularDirectoryNoFollow(directory),
              let items = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return false
        }
        return items.contains { item in
            !item.lastPathComponent.hasPrefix(".")
                && SecureFileIO.isRegularDirectoryNoFollow(item)
                && Self.readValidatedPlist(item.appendingPathComponent(Self.fileName)) != nil
        }
    }

    // MARK: Snapshot

    /// Creates a first-launch or post-delete safety backup if no valid backup exists yet. Must succeed before any write.
    @discardableResult
    func ensureInitialBackup() throws -> Backup? {
        guard !hasAnyBackup else { return nil }
        if hasBaselineMarker {
            return try createSnapshot(reason: Self.safetyBackupReason, kind: .automatic)
        }
        return try createSnapshot(reason: Self.initialBackupReason, kind: .baseline)
    }

    @discardableResult
    func createSnapshot(
        reason: String,
        kind: BackupKind? = nil,
        date: Date = Date(),
        allowCorruptCustomStorage: Bool = false
    ) throws -> Backup {
        try ensureDirectory()

        let resolvedKind = kind ?? BackupKind.infer(fromReason: reason)
        var dict: [String: Any] = [
            "createdAt": date,
            "reason": reason,
            "kind": resolvedKind.rawValue,
            "version": 1
        ]
        let hotkeys = symbolic.rawHotKeys()
        if !hotkeys.isEmpty { dict["symbolicHotKeys"] = hotkeys }
        dict["appMenus"] = appMenus.allShortcuts()
        dict["customMenuApps"] = appMenus.registeredDomains()
        if let customStorage {
            if allowCorruptCustomStorage {
                do {
                    let customHotkeys = try customStorage.load(quarantineOnCorruption: false)
                    dict["customHotkeysData"] = try JSONEncoder().encode(customHotkeys)
                } catch is CustomHotkeyStorage.StorageError {
                    // Leave customHotkeysData omitted so a pre-restore snapshot of system & app-menu preferences succeeds.
                }
            } else {
                let customHotkeys = try customStorage.load()
                dict["customHotkeysData"] = try JSONEncoder().encode(customHotkeys)
            }
        }

        let folder = SecureFileIO.uniqueTimestampedURL(in: directory, date: date)
        try SecureFileIO.ensureSecureDirectory(at: folder)
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        let plistURL = folder.appendingPathComponent(Self.fileName)
        try SecureFileIO.writeDataAtomically(data, to: plistURL)

        if resolvedKind == .baseline {
            try recordBaselineMarker()
        } else if resolvedKind == .automatic {
            pruneAutomaticBackupsIfNeeded()
        }

        return Backup(url: folder, createdAt: date, reason: reason, kind: resolvedKind)
    }

    private func pruneAutomaticBackupsIfNeeded() {
        let automatic = list().filter { $0.kind == .automatic }
        guard automatic.count > Self.maxAutomaticBackups else { return }
        for obsolete in automatic.dropFirst(Self.maxAutomaticBackups) {
            try? delete(obsolete)
        }
    }

    // MARK: Delete

    func delete(_ backup: Backup) throws {
        let folder = try validatedBackupDirectoryURL(forID: backup.id, url: backup.url)
        if backup.kind == .baseline && !hasBaselineMarker {
            try recordBaselineMarker()
        }
        try FileManager.default.removeItem(at: folder)
    }

    func deleteCorrupted(_ entry: CorruptedBackup) throws {
        let folder = try validatedBackupDirectoryURL(forID: entry.id, url: entry.url)
        try FileManager.default.removeItem(at: folder)
    }

    // MARK: Restore

    /// Writes the snapshot back exactly: keys added since are removed. Caller must re-activate settings.
    func restore(_ backup: Backup) throws {
        let payload = try loadPayload(backup)

        let previous = StoreSnapshot.capture(
            symbolic: symbolic,
            appMenus: appMenus,
            customStorage: customStorage
        )
        let allDomains = Set(payload.appMenus.keys)
            .union(previous.appMenus.keys)
            .filter { !MenuShortcutValidator.isProtectedDomain($0) }

        do {
            try symbolic.replaceAll(payload.symbolicHotKeys)

            for domain in allDomains {
                try appMenus.replace(domain: domain, with: payload.appMenus[domain], syncRegisteredDomains: false)
            }

            let targetDomains = payload.customMenuApps ?? Array(payload.appMenus.keys).sorted()
            try appMenus.setRegisteredDomains(targetDomains)

            if let customStorage, let customHotkeys = payload.customHotkeys {
                try customStorage.save(customHotkeys)
            }
        } catch {
            previous.restore(
                symbolic: symbolic,
                appMenus: appMenus,
                affectedAppMenuDomains: allDomains,
                customStorage: customStorage
            )
            throw error
        }
    }

    private static func readValidatedPlist(_ url: URL) -> BackupPayload? {
        guard let data = try? SecureFileIO.readDataNoFollow(at: url),
              let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              let version = dict["version"] as? Int, version == 1,
              let createdAt = dict["createdAt"] as? Date,
              let rawAppMenus = dict["appMenus"] as? [String: [String: String]] else {
            return nil
        }

        let reason = dict["reason"] as? String ?? ""
        let kind: BackupKind
        if let rawKind = dict["kind"] {
            guard let kindString = rawKind as? String,
                  let parsedKind = BackupKind(rawValue: kindString) else {
                return nil
            }
            kind = parsedKind
        } else {
            kind = BackupKind.infer(fromReason: reason)
        }

        var validatedAppMenus: [String: [String: String]] = [:]
        for (domain, items) in rawAppMenus {
            guard let validDomain = try? MenuShortcutValidator.validateDomain(domain) else {
                return nil
            }
            var validatedItems: [String: String] = [:]
            for (title, keyEquivalent) in items {
                guard let validTitle = try? MenuShortcutValidator.validateMenuTitle(title) else {
                    return nil
                }
                validatedItems[validTitle] = keyEquivalent
            }
            validatedAppMenus[validDomain] = validatedItems
        }

        var symbolicHotKeys: [String: Any]?
        if let rawSym = dict["symbolicHotKeys"] {
            guard let sym = rawSym as? [String: Any] else { return nil }
            symbolicHotKeys = sym
        }

        var customMenuApps: [String]?
        if let rawApps = dict["customMenuApps"] {
            guard let apps = rawApps as? [String],
                  apps.allSatisfy({ (try? MenuShortcutValidator.validateDomain($0)) != nil }) else {
                return nil
            }
            customMenuApps = apps
        }

        var customHotkeys: [CustomHotkey]?
        if let rawCustom = dict["customHotkeysData"] {
            guard let customData = rawCustom as? Data,
                  let decoded = try? JSONDecoder().decode([CustomHotkey].self, from: customData),
                  decoded.allSatisfy({ (try? $0.validate()) != nil }) else {
                return nil
            }
            customHotkeys = decoded
        }

        return BackupPayload(
            createdAt: createdAt,
            reason: reason,
            kind: kind,
            symbolicHotKeys: symbolicHotKeys,
            appMenus: validatedAppMenus,
            customMenuApps: customMenuApps,
            customHotkeys: customHotkeys
        )
    }
}
