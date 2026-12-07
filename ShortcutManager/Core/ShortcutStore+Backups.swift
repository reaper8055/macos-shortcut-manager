import Foundation

extension ShortcutStore {
    func loadBackupPayload(_ backup: Backup) throws -> BackupPayload {
        try backupManager.loadPayload(backup)
    }

    func currentLiveBackupPayload() -> BackupPayload {
        let capturedCustomHotkeys: [CustomHotkey]? = customStorageCorrupted ? nil : customHotkeys
        return StoreSnapshot.capture(
            symbolic: symbolic,
            appMenus: appMenus,
            customHotkeys: capturedCustomHotkeys,
            customStorage: nil
        ).makeBackupPayload(reason: "Current Live Settings")
    }

    func createBackup(reason: String = BackupManager.manualBackupReason) async throws {
        try await performBackupOperation {
            let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw ShortcutStoreError.emptyBackupName
            }
            guard trimmed.unicodeScalars.allSatisfy({
                !CharacterSet.controlCharacters.contains($0)
                    && !CharacterSet.newlines.contains($0)
                    && !MenuShortcutValidator.isBidiControlScalar($0)
            }) else {
                throw ShortcutStoreError.backupFailed(detail: "Backup name contains invalid characters.")
            }
            do {
                try self.backupManager.createSnapshot(reason: trimmed, kind: .manual)
            } catch {
                throw ShortcutStoreError.backupFailed(detail: error.localizedDescription)
            }
        }
    }

    func restore(_ backup: Backup, undoManager: UndoManager? = nil) async throws {
        let undoRef = UndoManagerRef(undoManager ?? self.undoManager)
        try await performBackupOperation(exclusive: true) {
            // Validate target snapshot BEFORE creating pre-restore safety snapshot so damaged backups never leave orphans.
            _ = try self.backupManager.loadPayload(backup)
            try self.backupManager.createSnapshot(
                reason: "Before restoring \(backup.id)",
                kind: .automatic,
                allowCorruptCustomStorage: self.customStorageCorrupted
            )
            try self.backupManager.restore(backup)
            undoRef.value?.removeAllActions()
            self.undoManager?.removeAllActions()
            self.backgroundError = nil
            self.lastImportSummary = nil
            self.lastImportWarnings = []
            self.loadCustomHotkeys()
            self.registerHotkeys()
            await self.applySystemChangesAndWait()
            await self.performReloadAppMenus()
        }
    }

    func deleteBackup(_ backup: Backup) async throws {
        try await performBackupOperation {
            do {
                try self.backupManager.delete(backup)
            } catch {
                throw ShortcutStoreError.backupDeleteFailed(detail: error.localizedDescription)
            }
        }
    }

    func deleteCorruptedBackup(_ entry: CorruptedBackup) async throws {
        try await performBackupOperation {
            do {
                try self.backupManager.deleteCorrupted(entry)
            } catch {
                throw ShortcutStoreError.backupDeleteFailed(detail: error.localizedDescription)
            }
        }
    }

    /// Serialises `body` on the store queue with the shutdown guard, the `isBackupOperationInProgress` flag
    /// and a trailing `refreshBackups()`. `exclusive` additionally blocks synchronous mutators for its duration.
    private func performBackupOperation(
        exclusive: Bool = false,
        _ body: @MainActor @Sendable @escaping () async throws -> Void
    ) async throws {
        try await enqueueStoreOperation {
            guard !self.isShutDown else {
                throw ShortcutStoreError.shutDown
            }
            defer { self.refreshBackups() }
            try await self.withOperationFlags(backup: true, exclusive: exclusive) {
                try await body()
            }
        }
    }
}
