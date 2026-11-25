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

    func list() -> [Backup] {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        return dirs.compactMap { dir -> Backup? in
            let file = dir.appendingPathComponent(Self.fileName)
            guard let dict = Self.readPlist(file) else { return nil }
            return Backup(url: dir, createdAt: dict["createdAt"] as? Date ?? .distantPast,
                          reason: dict["reason"] as? String ?? "")
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    var hasAnyBackup: Bool {
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return false }
        return dirs.contains { Self.readPlist($0.appendingPathComponent(Self.fileName)) != nil }
    }

    // MARK: Snapshot

    /// Creates a first-launch backup if none exists yet. Must succeed before any write.
    @discardableResult
    func ensureInitialBackup() throws -> Backup? {
        guard !hasAnyBackup else { return nil }
        return try createSnapshot(reason: "Original settings (before first change)")
    }

    @discardableResult
    func createSnapshot(reason: String, date: Date = Date()) throws -> Backup {
        var dict: [String: Any] = ["createdAt": date, "reason": reason, "version": 1]
        let hotkeys = symbolic.rawHotKeys()
        if !hotkeys.isEmpty { dict["symbolicHotKeys"] = hotkeys }
        dict["appMenus"] = appMenus.allShortcuts()
        dict["customMenuApps"] = appMenus.registeredDomains()
        if let customStorage, let customData = try? JSONEncoder().encode(customStorage.load()) {
            dict["customHotkeysData"] = customData
        }

        let fm = FileManager.default
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        var folder = directory.appendingPathComponent(formatter.string(from: date))
        var n = 2
        while fm.fileExists(atPath: folder.path) {
            folder = directory.appendingPathComponent("\(formatter.string(from: date))-\(n)")
            n += 1
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        let plistURL = folder.appendingPathComponent(Self.fileName)
        try data.write(to: plistURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: plistURL.path)
        return Backup(url: folder, createdAt: date, reason: reason)
    }

    // MARK: Restore

    /// Writes the snapshot back exactly: keys added since are removed. Caller must re-activate settings.
    func restore(_ backup: Backup) throws {
        guard let dict = Self.readPlist(backup.url.appendingPathComponent(Self.fileName)),
              let version = dict["version"] as? Int, version == 1,
              let saved = dict["appMenus"] as? [String: [String: String]] else {
            throw BackupError.unreadable(backup.id)
        }
        if let rawSym = dict["symbolicHotKeys"], !(rawSym is [String: Any]) {
            throw BackupError.unreadable(backup.id)
        }
        var decodedCustom: [CustomHotkey]?
        if let rawCustom = dict["customHotkeysData"] {
            guard let data = rawCustom as? Data,
                  let decoded = try? JSONDecoder().decode([CustomHotkey].self, from: data) else {
                throw BackupError.unreadable(backup.id)
            }
            decodedCustom = decoded
        }

        symbolic.replaceAll(dict["symbolicHotKeys"] as? [String: Any])

        let current = appMenus.allShortcuts()
        for domain in Set(saved.keys).union(current.keys) {
            appMenus.replace(domain: domain, with: saved[domain])
        }
        if let list = dict["customMenuApps"] as? [String] {
            appMenus.backend.setValue(list.isEmpty ? nil : list, forKey: AppMenuShortcutsProvider.customMenuAppsKey,
                                      domain: PreferenceDomains.universalAccess)
            appMenus.backend.synchronize(domain: PreferenceDomains.universalAccess)
        }
        if let customStorage, let decodedCustom {
            try customStorage.save(decodedCustom)
        }
    }

    private static func readPlist(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }
}
