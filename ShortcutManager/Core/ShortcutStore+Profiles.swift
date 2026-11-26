import Foundation

extension ShortcutStore {
    func makeProfile(includeSystem: Bool, includeAppMenus: Bool, includeCustom: Bool) -> ShortcutProfile {
        var profile = ShortcutProfile()
        if includeSystem {
            profile.system = systemEntries.compactMap { entry in
                guard entry.isCustomized, !entry.isReadOnly, case .system(let id) = entry.source else { return nil }
                return .init(id: id, name: entry.title, enabled: entry.isEnabled, combo: entry.combo)
            }
        }
        if includeAppMenus {
            profile.appMenus = appMenus.allShortcuts().flatMap { domain, items in
                items.map { ShortcutProfile.AppMenuItem(domain: domain, menuTitle: $0.key, keyEquivalent: $0.value) }
            }
            .sorted { ($0.domain, $0.menuTitle) < ($1.domain, $1.menuTitle) }
        }
        if includeCustom {
            profile.custom = customHotkeys
        }
        return profile
    }

    func previewImport(_ profile: ShortcutProfile) -> [ProfileChange] {
        ProfileImportPlanner.preview(
            profile,
            systemEntries: systemEntries,
            existingAppMenuShortcuts: { appMenus.shortcuts(in: $0) },
            customHotkeys: customHotkeys,
            layout: KeyboardLayout.shared
        )
    }

    func applyImport(_ profile: ShortcutProfile, disableExecutableScripts: Bool = false) async throws {
        try await enqueueStoreOperation {
            try await self.performApplyImport(profile, disableExecutableScripts: disableExecutableScripts)
        }
    }

    private func performApplyImport(_ profile: ShortcutProfile, disableExecutableScripts: Bool) async throws {
        try ensureCustomStorageWritable()
        let createdInitialBackup = try prepareForWriteWithStatus()

        if !createdInitialBackup {
            do {
                _ = try backupManager.createSnapshot(reason: "Before profile import")
            } catch {
                throw ShortcutStoreError.safetyBackupFailed(detail: error.localizedDescription)
            }
            refreshBackups()
        }

        let layout = KeyboardLayout.shared
        let plan = ProfileImportPlanner.plan(
            profile,
            existingAppMenuShortcuts: { appMenus.shortcuts(in: $0) },
            existingCustomHotkeys: customHotkeys,
            disableExecutableScripts: disableExecutableScripts,
            layout: layout
        )

        let previous = StoreSnapshot.capture(
            symbolic: symbolic,
            appMenus: appMenus,
            customHotkeys: customHotkeys
        )

        do {
            if !plan.systemUpdates.isEmpty {
                try symbolic.setShortcuts(plan.systemUpdates, layout: layout)
            }
            for entry in plan.appMenuDomains {
                try appMenus.replace(domain: entry.domain, with: entry.items)
            }
            if let nextCustom = plan.nextCustomHotkeys {
                try applyCommittedCustomHotkeys(nextCustom)
            }
        } catch {
            previous.restore(
                symbolic: symbolic,
                appMenus: appMenus,
                affectedAppMenuDomains: plan.validAppMenuDomains,
                applyCustomHotkeys: { previousCustom in
                    if self.customHotkeys != previousCustom {
                        try self.applyCommittedCustomHotkeys(previousCustom)
                    }
                }
            )
            registerHotkeys()
            reloadSystem()
            await performReloadAppMenus()
            throw ShortcutStoreError.profileImportRolledBack(detail: error.localizedDescription)
        }

        lastImportWarnings = plan.skippedMessages
        if !plan.systemUpdates.isEmpty {
            await applySystemChangesAndWait()
        }
        await performReloadAppMenus()
    }
}
