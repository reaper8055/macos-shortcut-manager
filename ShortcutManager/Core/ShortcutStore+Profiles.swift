import AppKit
import Foundation

/// Outcome of an applied `ShortcutProfile` import, used for post-import review banners.
struct ImportSummary: Equatable, Sendable {
    let sourceName: String
    let appliedCount: Int
    let disabledByGuardIDs: [UUID]
    let skippedMessages: [String]
}

extension ShortcutStore {
    private var isBundleInstalled: (String) -> Bool {
        let installedIDs = Set(installedApps.map(\.bundleID))
        return { bundleID in
            installedIDs.contains(bundleID)
                || NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
        }
    }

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

    func previewImport(_ profile: ShortcutProfile, policy: ScriptImportPolicy = .default) -> [ProfileChange] {
        ProfileImportPlanner.preview(
            profile,
            systemEntries: systemEntries,
            existingAppMenuShortcuts: { appMenus.shortcuts(in: $0) },
            customHotkeys: customHotkeys,
            policy: policy,
            layout: KeyboardLayout.shared,
            isAppInstalled: isBundleInstalled
        )
    }

    func applyImport(
        _ profile: ShortcutProfile,
        policy: ScriptImportPolicy = .default,
        sourceName: String? = nil,
        undoManager: UndoManager? = nil
    ) async throws {
        let undoRef = UndoManagerRef(undoManager ?? self.undoManager)
        try await enqueueStoreOperation {
            try await self.withOperationFlags(exclusive: true) {
                try await self.performApplyImport(
                    profile,
                    policy: policy,
                    sourceName: sourceName,
                    undoRef: undoRef
                )
            }
        }
    }

    private func performApplyImport(
        _ profile: ShortcutProfile,
        policy: ScriptImportPolicy,
        sourceName: String?,
        undoRef: UndoManagerRef
    ) async throws {
        guard !isShutDown else {
            throw ShortcutStoreError.shutDown
        }
        try ensureCustomStorageWritable()

        let layout = KeyboardLayout.shared
        let plan = ProfileImportPlanner.plan(
            profile,
            systemEntries: systemEntries,
            existingAppMenuShortcuts: { appMenus.shortcuts(in: $0) },
            existingCustomHotkeys: customHotkeys,
            policy: policy,
            layout: layout,
            isAppInstalled: isBundleInstalled
        )

        guard plan.hasChanges else {
            lastImportWarnings = plan.skippedMessages
            lastImportSummary = nil
            return
        }

        let createdInitialBackup = try prepareForWriteWithStatus()

        if !createdInitialBackup {
            do {
                _ = try backupManager.createSnapshot(reason: "Before profile import")
            } catch {
                throw ShortcutStoreError.safetyBackupFailed(detail: error.localizedDescription)
            }
            refreshBackups()
        }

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

        undoRef.value?.removeAllActions()
        undoManager?.removeAllActions()
        recordImportedGuardedHotkeys(plan.disabledByGuardIDs)
        lastImportWarnings = plan.skippedMessages
        if !plan.disabledByGuardIDs.isEmpty || !plan.skippedMessages.isEmpty {
            lastImportSummary = ImportSummary(
                sourceName: sourceName ?? "Profile",
                appliedCount: plan.appliedCount,
                disabledByGuardIDs: plan.disabledByGuardIDs,
                skippedMessages: plan.skippedMessages
            )
        } else {
            lastImportSummary = nil
        }

        if !plan.systemUpdates.isEmpty {
            await applySystemChangesAndWait()
        }
        await performReloadAppMenus()
    }
}
