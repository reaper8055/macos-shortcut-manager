import Foundation

/// A saved snapshot of every system preference this app can modify.
struct Backup: Identifiable, Hashable, Sendable {
    let url: URL
    let createdAt: Date
    let reason: String
    var id: String { url.lastPathComponent }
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
            guard let dict = Self.readValidatedPlist(file),
                  let createdAt = dict["createdAt"] as? Date else { return nil }
            return Backup(url: dir, createdAt: createdAt, reason: dict["reason"] as? String ?? "")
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
        guard (try? SecureFileIO.validateNoSymlinkComponents(at: backup.url)) != nil,
              SecureFileIO.isRegularDirectoryNoFollow(backup.url),
              let dict = Self.readValidatedPlist(backup.url.appendingPathComponent(Self.fileName)),
              let saved = dict["appMenus"] as? [String: [String: String]] else {
            throw BackupError.unreadable(backup.id)
        }
        var decodedCustom: [CustomHotkey]?
        if let rawCustom = dict["customHotkeysData"] as? Data {
            decodedCustom = try JSONDecoder().decode([CustomHotkey].self, from: rawCustom)
        }

        // Snapshot live state before mutating so partial failures can roll back cleanly.
        let previousSymbolic = symbolic.backend.value(forKey: SymbolicHotKeysProvider.key, domain: symbolic.domain) as? [String: Any]
        let previousAppMenus = appMenus.allShortcuts()
        let previousRegisteredDomains = appMenus.backend.value(
            forKey: AppMenuShortcutsProvider.customMenuAppsKey,
            domain: PreferenceDomains.universalAccess
        ) as? [String]
        let customExistedBefore = customStorage.map { SecureFileIO.pathExistsNoFollow($0.fileURL) } ?? false
        let previousCustomData = customStorage.flatMap { try? SecureFileIO.readDataNoFollow(at: $0.fileURL) }

        let allDomains = Set(saved.keys).union(previousAppMenus.keys).filter { !MenuShortcutValidator.isProtectedDomain($0) }

        do {
            try symbolic.replaceAll(dict["symbolicHotKeys"] as? [String: Any])

            for domain in allDomains {
                try appMenus.replace(domain: domain, with: saved[domain], syncRegisteredDomains: false)
            }

            let targetDomains = (dict["customMenuApps"] as? [String]) ?? Array(saved.keys).sorted()
            try appMenus.setRegisteredDomains(targetDomains)

            if let customStorage, let decodedCustom {
                try customStorage.save(decodedCustom)
            }
        } catch {
            // Roll back all stores to pre-restore state.
            try? symbolic.replaceAll(previousSymbolic)
            for domain in allDomains {
                try? appMenus.replace(domain: domain, with: previousAppMenus[domain], syncRegisteredDomains: false)
            }
            appMenus.backend.setValue(previousRegisteredDomains,
                                      forKey: AppMenuShortcutsProvider.customMenuAppsKey,
                                      domain: PreferenceDomains.universalAccess)
            try? appMenus.backend.synchronize(domain: PreferenceDomains.universalAccess)

            if let customStorage {
                if let previousCustomData {
                    try? SecureFileIO.writeDataAtomically(previousCustomData, to: customStorage.fileURL)
                } else if !customExistedBefore, SecureFileIO.isRegularFileNoFollow(customStorage.fileURL) {
                    try? FileManager.default.removeItem(at: customStorage.fileURL)
                }
            }
            throw error
        }
    }

    private static func readValidatedPlist(_ url: URL) -> [String: Any]? {
        guard let data = try? SecureFileIO.readDataNoFollow(at: url),
              let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              let version = dict["version"] as? Int, version == 1,
              dict["createdAt"] is Date,
              dict["appMenus"] is [String: [String: String]] else {
            return nil
        }
        if let rawSym = dict["symbolicHotKeys"], !(rawSym is [String: Any]) {
            return nil
        }
        if let rawApps = dict["customMenuApps"], !(rawApps is [String]) {
            return nil
        }
        if let rawCustom = dict["customHotkeysData"] {
            guard let data = rawCustom as? Data,
                  (try? JSONDecoder().decode([CustomHotkey].self, from: data)) != nil else {
                return nil
            }
        }
        return dict
    }
}
