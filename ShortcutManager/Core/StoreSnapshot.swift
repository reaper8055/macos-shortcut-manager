import Foundation

/// Captures and restores the full preferences + custom hotkeys state across providers for transactional rollback.
struct StoreSnapshot {
    let symbolicHotKeys: [String: Any]?
    let appMenus: [String: [String: String]]
    let registeredDomains: [String]
    let customHotkeys: [CustomHotkey]?
    let customDataExisted: Bool
    let rawCustomData: Data?

    static func capture(
        symbolic: SymbolicHotKeysProvider,
        appMenus: AppMenuShortcutsProvider,
        customHotkeys: [CustomHotkey]? = nil,
        customStorage: CustomHotkeyStorage? = nil
    ) -> StoreSnapshot {
        let customExisted = customStorage.map { SecureFileIO.pathExistsNoFollow($0.fileURL) } ?? false
        let rawCustom = customStorage.flatMap { try? SecureFileIO.readDataNoFollow(at: $0.fileURL) }
        return StoreSnapshot(
            symbolicHotKeys: symbolic.rawHotKeysIfPresent(),
            appMenus: appMenus.allShortcuts(),
            registeredDomains: appMenus.registeredDomains(),
            customHotkeys: customHotkeys,
            customDataExisted: customExisted,
            rawCustomData: rawCustom
        )
    }

    func makeBackupPayload(
        reason: String = "Current Live Settings",
        date: Date = Date(),
        kind: BackupKind = .manual
    ) -> BackupPayload {
        BackupPayload(
            createdAt: date,
            reason: reason,
            kind: kind,
            symbolicHotKeys: symbolicHotKeys,
            appMenus: appMenus,
            customMenuApps: registeredDomains,
            customHotkeys: customHotkeys
        )
    }

    func restore(
        symbolic: SymbolicHotKeysProvider,
        appMenus: AppMenuShortcutsProvider,
        affectedAppMenuDomains: Set<String> = [],
        customStorage: CustomHotkeyStorage? = nil,
        applyCustomHotkeys: (([CustomHotkey]) throws -> Void)? = nil
    ) {
        try? symbolic.replaceAll(symbolicHotKeys)

        let domainsToRestore = Set(appMenus.allShortcuts().keys)
            .union(self.appMenus.keys)
            .union(affectedAppMenuDomains)
            .filter { !MenuShortcutValidator.isProtectedDomain($0) }
        for domain in domainsToRestore {
            try? appMenus.replace(domain: domain, with: self.appMenus[domain], syncRegisteredDomains: false)
        }
        try? appMenus.setRegisteredDomains(registeredDomains)

        if let customHotkeys, let applyCustomHotkeys {
            try? applyCustomHotkeys(customHotkeys)
        } else if let customStorage {
            if let rawCustomData {
                try? SecureFileIO.writeDataAtomically(rawCustomData, to: customStorage.fileURL)
            } else if !customDataExisted, SecureFileIO.isRegularFileNoFollow(customStorage.fileURL) {
                try? FileManager.default.removeItem(at: customStorage.fileURL)
            }
        }
    }
}
