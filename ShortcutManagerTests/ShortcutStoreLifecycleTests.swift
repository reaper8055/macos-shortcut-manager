import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

@MainActor
private final class SpyHotKeyRegistry: HotKeyRegistering {
    private(set) var registered: [(token: UInt32, combo: KeyCombo)] = []
    private(set) var unregistered: [UInt32] = []
    private var nextToken: UInt32 = 1

    func register(_ combo: KeyCombo, handler: @escaping () -> Void) throws -> UInt32 {
        let token = nextToken
        nextToken += 1
        registered.append((token, combo))
        return token
    }

    func unregister(_ token: UInt32) {
        unregistered.append(token)
    }
}

@MainActor
final class ShortcutStoreLifecycleTests: XCTestCase {
    private var tempDir: TemporaryDirectory!
    private var backend: InMemoryPreferencesBackend!
    private var storage: CustomHotkeyStorage!
    private var backupDir: URL!
    private var activateCount = 0

    override func setUp() async throws {
        tempDir = try TemporaryDirectory(prefix: "ShortcutStoreLifecycleTests")
        backend = InMemoryPreferencesBackend.seededBaseline()
        storage = CustomHotkeyStorage(fileURL: tempDir.appendingPathComponent("hotkeys.json"))
        backupDir = tempDir.appendingPathComponent("Backups", isDirectory: true)
        activateCount = 0
    }

    override func tearDown() async throws {
        tempDir?.cleanup()
    }

    private func makeStore(activateResult: Bool = true) -> ShortcutStore {
        ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: backend,
            storage: storage,
            backupDirectory: backupDir,
            candidateDomains: { ["com.apple.TextEdit", "com.apple.Safari"] },
            activateSettings: { [weak self] in
                self?.activateCount += 1
                return activateResult
            }
        )
    }

    func testSystemShortcutFullLifecycleAndAutomaticInitialBackup() async throws {
        let store = makeStore()
        await store.reloadAll()

        XCTAssertTrue(store.backups.isEmpty, "No backup should exist before first write")

        // 1. Rebind system shortcut #64 (Spotlight)
        let newCombo = KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option])
        try store.setSystemShortcut(id: 64, combo: newCombo, enabled: true)

        XCTAssertEqual(store.backups.count, 1, "First write must automatically create initial safety backup")
        let entryAfterSet = store.entry(id: "system.64")
        XCTAssertEqual(entryAfterSet?.combo, newCombo)
        XCTAssertEqual(entryAfterSet?.isCustomized, true)
        XCTAssertEqual(entryAfterSet?.isEnabled, true)

        // 2. Disable system shortcut #64
        try store.setSystemEnabled(id: 64, enabled: false)
        XCTAssertEqual(store.entry(id: "system.64")?.isEnabled, false)
        XCTAssertEqual(store.entry(id: "system.64")?.combo, newCombo)

        // 3. Reset system shortcut #64 to macOS default
        try store.resetSystemShortcut(id: 64)
        let resetEntry = store.entry(id: "system.64")
        XCTAssertEqual(resetEntry?.isCustomized, false)
        XCTAssertEqual(resetEntry?.combo, resetEntry?.defaultCombo)
    }

    func testAppMenuShortcutCreateRenameAndDeleteFlow() async throws {
        let store = makeStore()
        await store.reloadAll()
        XCTAssertEqual(store.appMenuEntries.count, 1) // Global "Lock Screen"

        // 1. Create a new shortcut in TextEdit
        let zoomCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.control, .command])
        try await store.setAppMenuShortcut(
            domain: "com.apple.TextEdit",
            menuTitle: "Zoom",
            combo: zoomCombo
        )
        XCTAssertEqual(store.appMenuEntries.count, 2)
        XCTAssertNotNil(store.entry(id: "menu.com.apple.TextEdit.Zoom"))

        // 2. Rename "Zoom" to "Zoom Window" and change key combo
        let newCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_M), modifiers: [.control, .option, .command])
        try await store.setAppMenuShortcut(
            domain: "com.apple.TextEdit",
            menuTitle: "Zoom Window",
            combo: newCombo,
            replacing: "Zoom"
        )
        XCTAssertNil(store.entry(id: "menu.com.apple.TextEdit.Zoom"))
        XCTAssertEqual(store.entry(id: "menu.com.apple.TextEdit.Zoom Window")?.combo, newCombo)

        // 3. Delete "Zoom Window"
        try await store.removeAppMenuShortcut(domain: "com.apple.TextEdit", menuTitle: "Zoom Window")
        XCTAssertNil(store.entry(id: "menu.com.apple.TextEdit.Zoom Window"))
        XCTAssertEqual(store.appMenuEntries.count, 1)
    }

    func testAppMenuRenameWithTrailingWhitespacePreservesShortcut() async throws {
        let store = makeStore()
        await store.reloadAll()

        let zoomCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.control, .command])
        try await store.setAppMenuShortcut(domain: "com.apple.TextEdit", menuTitle: "Zoom", combo: zoomCombo)

        let updatedCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.control, .option, .command])
        try await store.setAppMenuShortcut(
            domain: "com.apple.TextEdit",
            menuTitle: "Zoom ",
            combo: updatedCombo,
            replacing: "Zoom"
        )
        let entry = store.entry(id: "menu.com.apple.TextEdit.Zoom")
        XCTAssertNotNil(entry)
        XCTAssertEqual(entry?.combo, updatedCombo)
    }

    func testCustomHotkeyCRUDAndPersistence() async throws {
        let store = makeStore()
        await store.reloadAll()
        XCTAssertTrue(store.customHotkeys.isEmpty)

        // 1. Add custom hotkey
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_T), modifiers: [.control, .option])
        var hotkey = CustomHotkey(
            name: "Open Terminal",
            combo: combo,
            action: HotkeyAction(kind: .shellScript, value: "echo hi")
        )
        try store.addCustomHotkey(hotkey)
        XCTAssertEqual(store.customHotkeys.count, 1)
        XCTAssertEqual(try storage.load().count, 1)

        // 2. Update custom hotkey
        hotkey.name = "Run Echo"
        try store.updateCustomHotkey(hotkey)
        XCTAssertEqual(store.customHotkey(id: hotkey.id)?.name, "Run Echo")
        XCTAssertEqual(try storage.load().first?.name, "Run Echo")

        // 3. Run action and verify lastActionFeedback
        await store.run(hotkey.action, hotkeyID: hotkey.id)
        XCTAssertEqual(
            store.lastActionFeedback,
            ActionFeedback(message: "hi", isError: false, hotkeyID: hotkey.id)
        )

        // 4. Delete custom hotkey
        try store.deleteCustomHotkey(id: hotkey.id)
        XCTAssertTrue(store.customHotkeys.isEmpty)
        XCTAssertTrue(try storage.load().isEmpty)
    }

    func testCrossSourceConflictDetectionAndResolution() async throws {
        let store = makeStore()
        await store.reloadAll()

        // System #79 ("Move left a space") is enabled with ⌃←
        let moveLeftCombo = KeyCombo(keyCode: UInt16(kVK_LeftArrow), modifiers: [.control])
        XCTAssertEqual(store.entry(id: "system.79")?.combo, moveLeftCombo)

        // Add a custom hotkey with the exact same combo
        let hotkey = CustomHotkey(
            name: "Conflicting Action",
            combo: moveLeftCombo,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
        )
        try store.addCustomHotkey(hotkey)

        XCTAssertTrue(store.conflictingIDs.contains("system.79"))
        XCTAssertTrue(store.conflictingIDs.contains("custom.\(hotkey.id.uuidString)"))

        // Disabling the custom hotkey resolves the conflict
        var disabled = hotkey
        disabled.isEnabled = false
        try store.updateCustomHotkey(disabled)

        XCTAssertFalse(store.conflictingIDs.contains("system.79"))
        XCTAssertFalse(store.conflictingIDs.contains("custom.\(hotkey.id.uuidString)"))
    }

    func testBackupRestoreFlowRestoresOriginalSettings() async throws {
        let store = makeStore()
        await store.reloadAll()

        // First mutation creates the "Original settings" backup
        try store.setSystemShortcut(id: 64, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.control]), enabled: true)
        try await store.setAppMenuShortcut(
            domain: "com.apple.Safari",
            menuTitle: "Show Favorites Bar",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_B), modifiers: [.command, .shift])
        )

        let originalBackup = try XCTUnwrap(store.backups.last)
        XCTAssertEqual(store.entry(id: "system.64")?.isCustomized, true)
        XCTAssertNotNil(store.entry(id: "menu.com.apple.Safari.Show Favorites Bar"))

        // Restore original backup
        try await store.restore(originalBackup)

        XCTAssertEqual(store.entry(id: "system.64")?.isCustomized, false)
        XCTAssertNil(store.entry(id: "menu.com.apple.Safari.Show Favorites Bar"))
        XCTAssertNotNil(store.entry(id: "menu.NSGlobalDomain.Lock Screen"))
    }

    func testDamagedBackupRestoreThrowsWithoutApplying() async throws {
        let store = makeStore()
        await store.reloadAll()

        let badFolder = backupDir.appendingPathComponent("bad-schema", isDirectory: true)
        try FileManager.default.createDirectory(at: badFolder, withIntermediateDirectories: true)
        let badData = try PropertyListSerialization.data(fromPropertyList: ["createdAt": Date()], format: .xml, options: 0)
        try badData.write(to: badFolder.appendingPathComponent(BackupManager.fileName))

        let callsBefore = activateCount
        let backupsCountBefore = store.backups.count
        await XCTAssertThrowsMatchingAsync(as: BackupManager.BackupError.self, "damaged backup") {
            try await store.restore(Backup(url: badFolder, createdAt: Date(), reason: "Bad"))
        }
        XCTAssertNil(store.backgroundError)
        XCTAssertEqual(activateCount, callsBefore, "Damaged backup restore must return before applySystemChanges")
        XCTAssertEqual(store.backups.count, backupsCountBefore, "Damaged backup restore must not create orphan pre-restore snapshot")
        XCTAssertFalse(store.backups.contains { $0.reason.hasPrefix("Before restoring ") })
        XCTAssertFalse(store.isBackupOperationInProgress)
        XCTAssertNotNil(store.entry(id: "menu.NSGlobalDomain.Lock Screen"), "Existing shortcuts must not be wiped")
    }

    func testStoreRestoreMidwayFailureRollsBackAllStoresAndCustomHotkeys() async throws {
        let initialCustom = CustomHotkey(
            name: "Initial Custom",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_I), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
        )
        try storage.save([initialCustom])

        let store = makeStore()
        await store.reloadAll()
        let baseline = try store.backupManager.createSnapshot(reason: "Baseline")

        try store.setSystemShortcut(id: 64, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]), enabled: true)
        try await store.setAppMenuShortcut(
            domain: "com.apple.TextEdit",
            menuTitle: "Zoom",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.command])
        )
        let preRestoreCustom = CustomHotkey(
            name: "Pre-Restore Custom",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_P), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.TextEdit")
        )
        try store.addCustomHotkey(preRestoreCustom)

        // Inject failure on universalAccess after symbolic & TextEdit were overwritten
        backend.setFailingSynchronizeDomains([PreferenceDomains.universalAccess])
        do {
            try await store.restore(baseline)
            XCTFail("Expected restore to throw on midway failure")
        } catch {}

        XCTAssertEqual(store.entry(id: "system.64")?.isCustomized, true)
        XCTAssertNotNil(store.entry(id: "menu.com.apple.TextEdit.Zoom"))
        XCTAssertEqual(store.customHotkeys.count, 2)
        XCTAssertEqual(try storage.load().map(\.name), [initialCustom.name, preRestoreCustom.name])
    }

    func testRestoreBackupRecoversCorruptedCustomStorage() async throws {
        let savedHotkey = CustomHotkey(
            name: "Saved Terminal",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_T), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
        )
        try storage.save([savedHotkey])

        let store = makeStore()
        await store.reloadAll()
        XCTAssertFalse(store.customStorageCorrupted)
        XCTAssertEqual(store.customHotkeys, [savedHotkey])

        let validBackup = try store.backupManager.createSnapshot(reason: "Valid baseline")
        store.refreshBackups()

        // Corrupt hotkeys.json on disk and reload -> store enters corrupted state with backgroundError
        try Data("{ bad json".utf8).write(to: storage.fileURL)
        await store.reloadAll()
        XCTAssertTrue(store.customStorageCorrupted)
        XCTAssertNotNil(store.backgroundError)

        let corruptedFilesBefore = try FileManager.default.contentsOfDirectory(at: tempDir.url, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".corrupted") }
            .count

        // Restoring the valid backup must succeed (creating a pre-restore safety snapshot without re-quarantining),
        // recover customHotkeys, and clear customStorageCorrupted + backgroundError.
        try await store.restore(validBackup)

        XCTAssertFalse(store.customStorageCorrupted)
        XCTAssertNil(store.backgroundError)
        XCTAssertEqual(store.customHotkeys, [savedHotkey])
        XCTAssertEqual(try storage.load(), [savedHotkey])
        XCTAssertTrue(store.backups.contains { $0.reason == "Before restoring \(validBackup.id)" })

        let corruptedFilesAfter = try FileManager.default.contentsOfDirectory(at: tempDir.url, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".corrupted") }
            .count
        XCTAssertEqual(corruptedFilesAfter, corruptedFilesBefore)
    }

    func testCorruptedCustomStorageBlocksOverwrite() async throws {
        try Data("{ bad json".utf8).write(to: storage.fileURL)
        let store = makeStore()
        await store.reloadAll()

        XCTAssertTrue(store.customStorageCorrupted)
        XCTAssertNotNil(store.backgroundError)

        let candidate = CustomHotkey(
            name: "Should Fail",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_S), modifiers: [.control]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
        )
        XCTAssertThrowsMatching(try store.addCustomHotkey(candidate), as: ShortcutStoreError.self, "customStorageCorrupted") {
            if case .customStorageCorrupted = $0 { return true }
            return false
        }
        XCTAssertEqual(try Data(contentsOf: storage.fileURL), Data("{ bad json".utf8))
    }

    func testFailingBackendPropagatesWriteErrors() async throws {
        let store = makeStore()
        await store.reloadAll()
        XCTAssertFalse(store.customStorageCorrupted)
        XCTAssertNil(store.backgroundError)

        backend.setFailingSynchronizeDomains([
            PreferenceDomains.symbolicHotKeys,
            "com.apple.TextEdit"
        ])

        XCTAssertThrowsError(try store.setSystemShortcut(
            id: 64,
            combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]),
            enabled: true
        ))
        XCTAssertThrowsError(try store.setSystemEnabled(id: 64, enabled: false))
        XCTAssertThrowsError(try store.resetSystemShortcut(id: 64))

        do {
            try await store.setAppMenuShortcut(
                domain: "com.apple.TextEdit",
                menuTitle: "Zoom",
                combo: KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.command])
            )
            XCTFail("Expected setAppMenuShortcut to throw")
        } catch {}

        do {
            try await store.removeAppMenuShortcut(domain: "com.apple.TextEdit", menuTitle: "Zoom")
            XCTFail("Expected removeAppMenuShortcut to throw")
        } catch {}
    }

    func testMultiRecorderOwnershipHandoff() {
        let store = makeStore()
        let first = UUID()
        let second = UUID()

        store.beginRecording(first)
        XCTAssertTrue(store.isRecording)
        XCTAssertEqual(store.activeRecorderID, first)

        store.beginRecording(second)
        XCTAssertTrue(store.isRecording)
        XCTAssertEqual(store.activeRecorderID, second)

        // Ending the displaced recorder does not clear the active one
        store.endRecording(first)
        XCTAssertTrue(store.isRecording)
        XCTAssertEqual(store.activeRecorderID, second)

        store.endRecording(second)
        XCTAssertFalse(store.isRecording)
        XCTAssertNil(store.activeRecorderID)
    }

    func testInjectedHotKeyRegistryAndPausedDefaults() throws {
        let suiteName = "ShortcutStoreLifecycleTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let spy = SpyHotKeyRegistry()
        let store = ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: backend,
            storage: storage,
            backupDirectory: backupDir,
            liveHotkeys: true,
            hotKeyRegistry: spy,
            userDefaults: defaults
        )

        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .option])
        try store.addCustomHotkey(CustomHotkey(
            name: "Spy Hotkey",
            combo: combo,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
        ))
        XCTAssertEqual(spy.registered.count, 1)

        store.customHotkeysPaused = true
        XCTAssertTrue(defaults.bool(forKey: AppSettingsKey.customHotkeysPaused))
        XCTAssertEqual(spy.unregistered, [1])
    }

    func testCreateBackupRejectsEmptyNameAndInvalidCharacters() async {
        let store = makeStore()
        await XCTAssertThrowsMatchingAsync(as: ShortcutStoreError.self, "emptyBackupName", operation: {
            try await store.createBackup(reason: "   ")
        }) {
            $0 == .emptyBackupName
        }
        await XCTAssertThrowsMatchingAsync(as: ShortcutStoreError.self, "backupFailed", operation: {
            try await store.createBackup(reason: "Bad\u{202E}Backup")
        }) {
            if case .backupFailed = $0 { return true }
            return false
        }
    }

    func testCreateBackupSerializesThroughStoreQueue() async throws {
        let store = makeStore()
        await store.reloadAll()

        async let appMenuMutation: Void = store.setAppMenuShortcut(
            domain: "com.apple.TextEdit",
            menuTitle: "Zoom",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.command])
        )
        async let backupTask: Void = store.createBackup(reason: "Serialized snapshot")
        _ = try await (appMenuMutation, backupTask)

        XCTAssertTrue(store.backups.contains { $0.reason == "Serialized snapshot" })
        XCTAssertNotNil(store.entry(id: "menu.com.apple.TextEdit.Zoom"))
    }

    func testShutdownIsIdempotentAndRejectsSubsequentMutations() async {
        var shutdownCount = 0
        let store = ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: backend,
            storage: storage,
            backupDirectory: backupDir,
            onShutdown: { shutdownCount += 1 }
        )

        store.shutdown()
        store.shutdown()
        XCTAssertEqual(shutdownCount, 1)

        await XCTAssertThrowsMatchingAsync(as: ShortcutStoreError.self, "shutDown", operation: {
            try await store.createBackup(reason: "After shutdown")
        }) {
            $0 == .shutDown
        }
        XCTAssertThrowsMatching(try store.setSystemEnabled(id: 64, enabled: false), as: ShortcutStoreError.self, "shutDown") {
            $0 == .shutDown
        }
    }

    func testUnwritableBackupDirectoryBlocksSystemAndAppMenuMutations() async throws {
        let readOnlyParent = tempDir.appendingPathComponent("ReadOnly", isDirectory: true)
        try FileManager.default.createDirectory(at: readOnlyParent, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: readOnlyParent.path)

        let unwritableBackupDir = readOnlyParent.appendingPathComponent("Backups", isDirectory: true)
        let freshBackend = InMemoryPreferencesBackend()
        let store = ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: freshBackend,
            storage: storage,
            backupDirectory: unwritableBackupDir
        )

        XCTAssertThrowsMatching(
            try store.setSystemShortcut(
                id: 64,
                combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]),
                enabled: true
            ),
            as: ShortcutStoreError.self,
            "safetyBackupFailed"
        ) {
            if case .safetyBackupFailed = $0 { return true }
            return false
        }
        XCTAssertNil(freshBackend.value(forKey: SymbolicHotKeysProvider.key, domain: PreferenceDomains.symbolicHotKeys))

        await XCTAssertThrowsMatchingAsync(as: ShortcutStoreError.self, "safetyBackupFailed", operation: {
            try await store.setAppMenuShortcut(
                domain: PreferenceDomains.global,
                menuTitle: "Test",
                combo: KeyCombo(keyCode: UInt16(kVK_ANSI_T), modifiers: [.command])
            )
        }) {
            if case .safetyBackupFailed = $0 { return true }
            return false
        }
        XCTAssertNil(freshBackend.value(forKey: AppMenuShortcutsProvider.key, domain: PreferenceDomains.global))
    }

    func testActivateSettingsFailureSetsNeedsLogoutBanner() async throws {
        let (activatedStream, activatedContinuation) = AsyncStream<Void>.makeStream()
        let store = ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: InMemoryPreferencesBackend(),
            storage: storage,
            backupDirectory: backupDir,
            activateSettings: {
                activatedContinuation.yield()
                activatedContinuation.finish()
                return false
            }
        )

        XCTAssertFalse(store.needsLogout)
        let done = expectation(description: "needsLogout transitions to true")
        let observerTask = Task { @MainActor in
            for await _ in activatedStream {}
            while !store.needsLogout && !Task.isCancelled {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    withObservationTracking {
                        _ = store.needsLogout
                    } onChange: {
                        continuation.resume()
                    }
                }
            }
            if store.needsLogout {
                done.fulfill()
            }
        }
        defer { observerTask.cancel() }

        try store.setSystemEnabled(id: 64, enabled: false)
        await fulfillment(of: [done], timeout: 5.0)
        XCTAssertTrue(store.needsLogout)
    }

    func testAppStoreFactoryIsolationAndShutdownCleanup() throws {
        XCTAssertTrue(AppEnvironment.isRunningTests)

        let storeA = AppStoreFactory.makeStore()
        let storeB = AppStoreFactory.makeStore()
        defer {
            storeA.shutdown()
            storeB.shutdown()
        }

        let rootA = storeA.storage.fileURL.deletingLastPathComponent()
        let rootB = storeB.storage.fileURL.deletingLastPathComponent()
        XCTAssertNotEqual(rootA, rootB, "AppStoreFactory must create UUID-isolated temp directories")

        storeA.customHotkeysPaused = true
        XCTAssertFalse(storeB.customHotkeysPaused, "AppStoreFactory must isolate UserDefaults across test store instances")

        try storeA.addCustomHotkey(CustomHotkey(
            name: "Isolated Test Hotkey",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_I), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
        ))
        XCTAssertTrue(FileManager.default.fileExists(atPath: rootA.path))

        storeA.shutdown()
        XCTAssertFalse(FileManager.default.fileExists(atPath: rootA.path), "shutdown() must clean up AppStoreFactory tempRoot")
    }

    func testLoadCustomHotkeysNormalizesFunctionAndNumericPadModifiers() throws {
        let persisted = CustomHotkey(
            name: "Normalized On Load",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command, .function, .numericPad]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
        )
        try storage.save([persisted])

        let store = makeStore()
        store.loadCustomHotkeys()

        let loaded = try XCTUnwrap(store.customHotkeys.first)
        XCTAssertEqual(loaded.combo, KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command]))
        XCTAssertFalse(loaded.combo?.modifiers.contains(.function) ?? true)
        XCTAssertFalse(loaded.combo?.modifiers.contains(.numericPad) ?? true)
    }

    func testDeleteValidAndCorruptedBackupsUpdatesStoreAndRecoversFromExternalDeletion() async throws {
        let store = makeStore()
        await store.reloadAll()

        try await store.createBackup(reason: "First manual")
        try await store.createBackup(reason: "Second manual")
        XCTAssertEqual(store.backups.count, 2)

        // Add a corrupted folder and refresh
        let damagedFolder = backupDir.appendingPathComponent("corrupt-folder", isDirectory: true)
        try FileManager.default.createDirectory(at: damagedFolder, withIntermediateDirectories: true)
        try Data("invalid".utf8).write(to: damagedFolder.appendingPathComponent(BackupManager.fileName))
        store.refreshBackups()
        XCTAssertEqual(store.corruptedBackups.count, 1)

        let firstBackup = try XCTUnwrap(store.backups.first)
        try await store.deleteBackup(firstBackup)
        XCTAssertEqual(store.backups.count, 1)
        XCTAssertFalse(store.isBackupOperationInProgress)

        let corrupted = try XCTUnwrap(store.corruptedBackups.first)
        try await store.deleteCorruptedBackup(corrupted)
        XCTAssertTrue(store.corruptedBackups.isEmpty)
        XCTAssertFalse(store.isBackupOperationInProgress)

        // Simulate external Finder deletion before calling store.deleteBackup -> throws and refreshes state in defer
        let remaining = try XCTUnwrap(store.backups.first)
        try FileManager.default.removeItem(at: remaining.url)
        await XCTAssertThrowsMatchingAsync(as: ShortcutStoreError.self, "backupDeleteFailed", operation: {
            try await store.deleteBackup(remaining)
        }) {
            if case .backupDeleteFailed = $0 { return true }
            return false
        }
        XCTAssertTrue(store.backups.isEmpty, "refreshBackups() in defer must drop externally vanished backup")
        XCTAssertFalse(store.isBackupOperationInProgress)
    }

    func testChainedFilterCriteriaActionKindSearchAndAvailableCategories() async throws {
        let store = makeStore()
        await store.reloadAll()

        let sharedCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_G), modifiers: [.control, .option])
        let shellCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_S), modifiers: [.control, .option])
        let launchEnabled = CustomHotkey(
            name: "Launch Finder",
            combo: sharedCombo,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder"),
            isEnabled: true
        )
        let shellEnabled = CustomHotkey(
            name: "Git Status Script",
            combo: shellCombo,
            action: HotkeyAction(kind: .shellScript, value: "git status"),
            isEnabled: true
        )
        let shellDisabled = CustomHotkey(
            name: "Nightly Cleanup",
            combo: shellCombo,
            action: HotkeyAction(kind: .shellScript, value: "echo clean"),
            isEnabled: false
        )
        let appleEnabled = CustomHotkey(
            name: "Dark Mode Toggle",
            combo: sharedCombo,
            action: HotkeyAction(kind: .appleScript, value: "beep"),
            isEnabled: true
        )
        try store.addCustomHotkey(launchEnabled)
        try store.addCustomHotkey(shellEnabled)
        try store.addCustomHotkey(shellDisabled)
        try store.addCustomHotkey(appleEnabled)

        // Customize system #64 (Spotlight) so we have both customized and default system entries.
        try store.setSystemShortcut(
            id: 64,
            combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]),
            enabled: true
        )

        // 1. displayCategory(for:)
        let shellEntry = try XCTUnwrap(store.entry(id: ShortcutEntry.id(forCustom: shellEnabled.id)))
        let sys64Entry = try XCTUnwrap(store.entry(id: ShortcutEntry.id(forSystem: 64)))
        let lockEntry = try XCTUnwrap(store.entry(id: ShortcutEntry.id(forAppMenu: PreferenceDomains.global, title: "Lock Screen")))
        XCTAssertEqual(store.displayCategory(for: shellEntry), HotkeyAction.Kind.shellScript.label)
        XCTAssertEqual(store.displayCategory(for: sys64Entry), "Spotlight")
        XCTAssertEqual(store.displayCategory(for: lockEntry), "All Applications")

        // 2. Action-kind text search ("shell", "applescript", "launch app") + comboFilter respect
        XCTAssertEqual(
            Set(store.filteredEntries(scope: .all, criteria: ShortcutFilterCriteria(query: "shell")).map(\.id)),
            [ShortcutEntry.id(forCustom: shellEnabled.id), ShortcutEntry.id(forCustom: shellDisabled.id)]
        )
        XCTAssertEqual(
            store.filteredEntries(scope: .all, criteria: ShortcutFilterCriteria(query: "applescript")).map(\.id),
            [ShortcutEntry.id(forCustom: appleEnabled.id)]
        )
        XCTAssertEqual(
            store.filteredEntries(
                scope: .all,
                criteria: ShortcutFilterCriteria(query: "shell", comboFilter: sharedCombo)
            ),
            []
        )

        // 3. availableFilterCategoryItems(for:sourceFilter:) sorted cleanly by name
        let customCats = store.availableFilterCategoryItems(for: .custom)
        XCTAssertEqual(customCats.map(\.name), ["Launch App", "Run AppleScript", "Run Shell Script"])
        XCTAssertEqual(customCats.map(\.count), [1, 1, 2])

        let appMenuCats = store.availableFilterCategoryItems(for: .all, sourceFilter: .appMenu)
        XCTAssertEqual(appMenuCats.map(\.name), ["All Applications"])
        XCTAssertEqual(appMenuCats.map(\.count), [1])

        // 4. Strict AND chaining across all 6 facets
        let allSixMatch = ShortcutFilterCriteria(
            query: "script",
            comboFilter: shellCombo,
            sourceFilter: .custom,
            categoryFilter: HotkeyAction.Kind.shellScript.label,
            enabledFilter: .enabled,
            modifiedOnly: true
        )
        XCTAssertEqual(
            store.filteredEntries(scope: .all, criteria: allSixMatch).map(\.id),
            [ShortcutEntry.id(forCustom: shellEnabled.id)]
        )

        var disabledOnly = allSixMatch
        disabledOnly.query = "cleanup"
        disabledOnly.enabledFilter = .disabled
        XCTAssertEqual(
            store.filteredEntries(scope: .all, criteria: disabledOnly).map(\.id),
            [ShortcutEntry.id(forCustom: shellDisabled.id)]
        )

        var wrongSource = allSixMatch
        wrongSource.sourceFilter = .system
        XCTAssertTrue(store.filteredEntries(scope: .all, criteria: wrongSource).isEmpty)

        // 5. modifiedOnly distinguishes customized system entries (#64 & #79 in seededBaseline) from non-customized defaults
        let modifiedSystem = store.filteredEntries(
            scope: .systemAll,
            criteria: ShortcutFilterCriteria(modifiedOnly: true)
        )
        XCTAssertEqual(modifiedSystem.map(\.id), [ShortcutEntry.id(forSystem: 64), ShortcutEntry.id(forSystem: 79)])
        try store.resetSystemShortcut(id: 79)
        let afterResetModified = store.filteredEntries(
            scope: .systemAll,
            criteria: ShortcutFilterCriteria(modifiedOnly: true)
        )
        XCTAssertEqual(afterResetModified.map(\.id), [ShortcutEntry.id(forSystem: 64)])

        // 6. filteredConflictGroups(criteria:) + availableFilterCategoryItems(for: .conflicts)
        // Both launchEnabled and appleEnabled share `sharedCombo` -> 1 conflict group
        XCTAssertEqual(store.conflictGroups.count, 1)
        XCTAssertEqual(
            store.filteredConflictGroups(criteria: ShortcutFilterCriteria(query: "applescript")).count,
            1
        )
        XCTAssertEqual(
            store.filteredConflictGroups(criteria: ShortcutFilterCriteria(sourceFilter: .system)).count,
            0
        )
        XCTAssertEqual(
            store.filteredConflictGroups(criteria: ShortcutFilterCriteria(categoryFilter: "Launch App")).count,
            1
        )
        XCTAssertEqual(
            store.availableFilterCategoryItems(for: .conflicts).map(\.name),
            ["Launch App", "Run AppleScript"]
        )
    }

    func testUIStateFilterSanitizationAndClearAllFilters() {
        let ui = UIState()
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command])

        ui.searchText = "spotlight"
        ui.comboFilter = combo
        ui.sourceFilter = .system
        ui.categoryFilter = "Spotlight"
        ui.enabledFilter = .enabled
        ui.modifiedOnly = true
        XCTAssertTrue(ui.hasActiveFilters)

        // Switching to .conflicts keeps sourceFilter, categoryFilter and modifiedOnly, but resets the hidden State facet
        ui.requestSelectSidebar(.conflicts)
        XCTAssertEqual(ui.sidebar, .conflicts)
        XCTAssertEqual(ui.sourceFilter, .system)
        XCTAssertEqual(ui.categoryFilter, "Spotlight")
        XCTAssertEqual(ui.enabledFilter, .all)
        XCTAssertTrue(ui.modifiedOnly)
        ui.enabledFilter = .enabled

        // Switching away from .all/.conflicts to .systemAll resets sourceFilter but preserves category, search, combo, enabled, modifiedOnly
        ui.requestSelectSidebar(.systemAll)
        XCTAssertEqual(ui.sourceFilter, .all)
        XCTAssertEqual(ui.categoryFilter, "Spotlight")
        XCTAssertEqual(ui.searchText, "spotlight")
        XCTAssertEqual(ui.comboFilter, combo)
        XCTAssertEqual(ui.enabledFilter, .enabled)
        XCTAssertTrue(ui.modifiedOnly)

        // Switching to .systemCategory resets categoryFilter while preserving search, combo, enabled, modifiedOnly
        ui.requestSelectSidebar(.systemCategory("Mission Control"))
        XCTAssertNil(ui.categoryFilter)
        XCTAssertEqual(ui.searchText, "spotlight")
        XCTAssertEqual(ui.comboFilter, combo)
        XCTAssertEqual(ui.enabledFilter, .enabled)
        XCTAssertTrue(ui.modifiedOnly)

        // Switching to .appMenuDomain via dirty-draft discard sanitizes sourceFilter, categoryFilter & modifiedOnly
        ui.sourceFilter = .custom
        ui.categoryFilter = "All Applications"
        ui.hasUnsavedDetailEdits = true
        ui.requestSelectSidebar(.appMenuDomain(PreferenceDomains.global))
        XCTAssertEqual(ui.sidebar, .systemCategory("Mission Control"))
        ui.confirmDiscardPendingNavigation()
        XCTAssertEqual(ui.sidebar, .appMenuDomain(PreferenceDomains.global))
        XCTAssertEqual(ui.sourceFilter, .all)
        XCTAssertNil(ui.categoryFilter)
        XCTAssertEqual(ui.searchText, "spotlight")
        XCTAssertEqual(ui.comboFilter, combo)
        XCTAssertEqual(ui.enabledFilter, .enabled)
        XCTAssertFalse(ui.modifiedOnly, "App Menu scopes hide the Modified facet, so it must reset")

        // clearAllFilters resets all 6 facets
        ui.clearAllFilters()
        XCTAssertFalse(ui.hasActiveFilters)
        XCTAssertTrue(ui.filterCriteria.isEmpty)
        XCTAssertEqual(ui.searchText, "")
        XCTAssertNil(ui.comboFilter)
        XCTAssertEqual(ui.sourceFilter, .all)
        XCTAssertNil(ui.categoryFilter)
        XCTAssertEqual(ui.enabledFilter, .all)
        XCTAssertFalse(ui.modifiedOnly)
    }

    func testAvailableFilterCategoryItemsAndInferredCategoryMetadata() async throws {
        let tempDir = try TemporaryDirectory(prefix: "CategoryMetadataItems")
        defer { tempDir.cleanup() }
        let store = ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: InMemoryPreferencesBackend.seededBaseline(),
            candidateDomains: { ["com.apple.Safari"] }
        )
        await store.reloadAll()

        try await store.setAppMenuShortcut(
            domain: "com.apple.Safari",
            menuTitle: "Show Web Inspector",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_I), modifiers: [.option, .command])
        )
        try store.addCustomHotkey(CustomHotkey(
            name: "Open Terminal",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_T), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
        ))
        try store.addCustomHotkey(CustomHotkey(
            name: "Run Morning Shortcut",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_M), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .runShortcut, value: "Morning")
        ))

        XCTAssertEqual(CategoryPresentation.systemCategoryIcon("App Shortcuts"), "menubar.arrow.up.rectangle")
        XCTAssertEqual(
            ShortcutCategoryKind.allCases.map(\.sectionTitle),
            ["System Groups", "Applications", "Custom Actions"]
        )

        // Name & count parity with a direct tally of displayCategory over the scope
        let richAll = store.availableFilterCategoryItems(for: .all)
        var expectedCounts: [String: Int] = [:]
        for entry in store.allEntries { expectedCounts[store.displayCategory(for: entry), default: 0] += 1 }
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: richAll.map { ($0.name, $0.count) }), expectedCounts)
        XCTAssertEqual(Set(richAll.map(\.id)).count, richAll.count, "Every FilterCategoryItem id must be unique")

        // System scope items carry .systemGroup + SidebarItem icons (including App Shortcuts)
        let systemItems = store.availableFilterCategoryItems(for: .all, sourceFilter: .system)
        XCTAssertTrue(systemItems.allSatisfy { $0.kind == .systemGroup })
        let appShortcutsItem = try XCTUnwrap(systemItems.first(where: { $0.name == "App Shortcuts" }))
        XCTAssertEqual(appShortcutsItem.systemImage, "menubar.arrow.up.rectangle")
        XCTAssertEqual(appShortcutsItem.count, 1)
        let missionControlItem = try XCTUnwrap(systemItems.first(where: { $0.name == "Mission Control" }))
        XCTAssertEqual(missionControlItem.systemImage, "macwindow.on.rectangle")

        // App Menu scope items distinguish global ("globe") vs per-app ("app")
        let appItems = store.availableFilterCategoryItems(for: .all, sourceFilter: .appMenu)
        XCTAssertEqual(appItems.count, 2)
        XCTAssertTrue(appItems.allSatisfy { $0.kind == .application })
        let globalAppItem = try XCTUnwrap(appItems.first(where: { $0.name == "All Applications" }))
        XCTAssertEqual(globalAppItem.systemImage, "globe")
        let safariAppItem = try XCTUnwrap(appItems.first(where: { $0.name != "All Applications" }))
        XCTAssertEqual(safariAppItem.systemImage, "app")

        // Custom scope items carry .actionType + HotkeyAction.Kind.systemImage
        let customItems = store.availableFilterCategoryItems(for: .custom)
        XCTAssertEqual(customItems.map(\.name), ["Launch App", "Run Shortcut (Shortcuts app)"])
        XCTAssertEqual(customItems.map(\.kind), [.actionType, .actionType])
        XCTAssertEqual(customItems.map(\.systemImage), ["app.badge", "square.2.layers.3d"])

        // Static metadata inference for 0-count preserved category filters
        let actionMeta = CategoryPresentation.inferredMetadata(for: "Run Shell Script")
        XCTAssertEqual(actionMeta.kind, .actionType)
        XCTAssertEqual(actionMeta.systemImage, "terminal")

        let globalMeta = CategoryPresentation.inferredMetadata(for: "All Applications")
        XCTAssertEqual(globalMeta.kind, .application)
        XCTAssertEqual(globalMeta.systemImage, "globe")

        let appShortcutsMeta = CategoryPresentation.inferredMetadata(for: "App Shortcuts")
        XCTAssertEqual(appShortcutsMeta.kind, .systemGroup)
        XCTAssertEqual(appShortcutsMeta.systemImage, "menubar.arrow.up.rectangle")

        let otherSystemMeta = CategoryPresentation.inferredMetadata(for: "Other")
        XCTAssertEqual(otherSystemMeta.kind, .systemGroup)
        XCTAssertEqual(otherSystemMeta.systemImage, "gearshape")

        let unknownAppMeta = CategoryPresentation.inferredMetadata(for: "Uninstalled FooApp")
        XCTAssertEqual(unknownAppMeta.kind, .application)
        XCTAssertEqual(unknownAppMeta.systemImage, "tag")
    }
}
