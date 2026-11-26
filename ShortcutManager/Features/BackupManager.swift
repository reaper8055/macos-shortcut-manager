import Foundation

/// A saved snapshot of every system preference this app can modify.
struct Backup: Identifiable, Hashable, Sendable {
    let url: URL
    let createdAt: Date
    let reason: String
    var id: String { url.lastPathComponent }
}

/// Decoded and validated contents of a `backup.plist` file.
struct BackupPayload {
    let createdAt: Date
    let reason: String
    let symbolicHotKeys: [String: Any]?
    let appMenus: [String: [String: String]]
    let customMenuApps: [String]?
    let customHotkeys: [CustomHotkey]?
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

    enum BackupError: LocalizedError {
        case unreadable(String)
        var errorDescription: String? {
            switch self { case .unreadable(let name): "Backup \(name) is damaged or unreadable." }
        }
    }

    // MARK: Listing

    func ensureDirectory() throws {
        try SecureFileIO.ensureSecureDirectory(at: directory)
    }

    func list() -> [Backup] {
        let fm = FileManager.default
        guard (try? SecureFileIO.validateNoSymlinkComponents(at: directory)) != nil,
              SecureFileIO.isRegularDirectoryNoFollow(directory),
              let dirs = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        return dirs.compactMap { dir -> Backup? in
            guard SecureFileIO.isRegularDirectoryNoFollow(dir) else { return nil }
            let file = dir.appendingPathComponent(Self.fileName)
            guard let payload = Self.readValidatedPlist(file) else { return nil }
            return Backup(url: dir, createdAt: payload.createdAt, reason: payload.reason)
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    var hasAnyBackup: Bool {
        guard (try? SecureFileIO.validateNoSymlinkComponents(at: directory)) != nil,
              SecureFileIO.isRegularDirectoryNoFollow(directory),
              let dirs = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return false }
        return dirs.contains { dir in
            SecureFileIO.isRegularDirectoryNoFollow(dir)
                && Self.readValidatedPlist(dir.appendingPathComponent(Self.fileName)) != nil
        }
    }

    // MARK: Snapshot

    /// Creates a first-launch backup if none exists yet. Must succeed before any write.
    @discardableResult
    func ensureInitialBackup() throws -> Backup? {
        guard !hasAnyBackup else { return nil }
        return try createSnapshot(reason: "Original settings (before first change)")
    }

    @discardableResult
    func createSnapshot(reason: String, date: Date = Date(), allowCorruptCustomStorage: Bool = false) throws -> Backup {
        try ensureDirectory()

        var dict: [String: Any] = ["createdAt": date, "reason": reason, "version": 1]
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
        return Backup(url: folder, createdAt: date, reason: reason)
    }

    // MARK: Restore

    /// Writes the snapshot back exactly: keys added since are removed. Caller must re-activate settings.
    func restore(_ backup: Backup) throws {
        let id = backup.id
        guard !id.isEmpty,
              id != ".",
              id != "..",
              !id.contains("/"),
              !id.contains("\\"),
              !id.contains("\0"),
              backup.url.standardizedFileURL.deletingLastPathComponent() == directory.standardizedFileURL,
              (try? SecureFileIO.validateNoSymlinkComponents(at: backup.url)) != nil,
              SecureFileIO.isRegularDirectoryNoFollow(backup.url),
              let payload = Self.readValidatedPlist(backup.url.appendingPathComponent(Self.fileName)) else {
            throw BackupError.unreadable(backup.id)
        }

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
              let appMenus = dict["appMenus"] as? [String: [String: String]] else {
            return nil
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
            reason: dict["reason"] as? String ?? "",
            symbolicHotKeys: symbolicHotKeys,
            appMenus: appMenus,
            customMenuApps: customMenuApps,
            customHotkeys: customHotkeys
        )
    }
}
