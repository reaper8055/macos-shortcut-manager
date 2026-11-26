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
final class ShortcutStoreFlowTests: XCTestCase {
    private var tempDir: URL!
    private var backend: InMemoryPreferencesBackend!
    private var storage: CustomHotkeyStorage!
    private var backupDir: URL!
    private var activateCount = 0

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShortcutStoreFlowTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        backend = InMemoryPreferencesBackend([
            PreferenceDomains.symbolicHotKeys: [
                SymbolicHotKeysProvider.key: [
                    "79": [
                        "enabled": true,
                        "value": ["type": "standard", "parameters": [65535, 123, 0x840000]] as [String: Any]
                    ] as [String: Any]
                ]
            ],
            PreferenceDomains.global: [
                AppMenuShortcutsProvider.key: ["Lock Screen": "@\u{238b}"]
            ],
            PreferenceDomains.universalAccess: [
                AppMenuShortcutsProvider.customMenuAppsKey: [PreferenceDomains.global]
            ]
        ])

        storage = CustomHotkeyStorage(fileURL: tempDir.appendingPathComponent("hotkeys.json"))
        backupDir = tempDir.appendingPathComponent("Backups", isDirectory: true)
        activateCount = 0
    }

    override func tearDown() async throws {
        if let tempDir {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tempDir.path)
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    private func makeStore(activateResult: Bool = true) -> ShortcutStore {
        ShortcutStore(
            backend: backend,
            storage: storage,
            backupDirectory: backupDir,
            candidateDomains: { ["com.apple.TextEdit", "com.apple.Safari"] },
            liveHotkeys: false,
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

    func testProfileExportPreviewAndImportFlow() async throws {
        let store = makeStore()
        await store.reloadAll()

        let customCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_B), modifiers: [.control, .option])
        let custom = CustomHotkey(
            name: "Open Safari",
            combo: customCombo,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Safari")
        )
        try store.addCustomHotkey(custom)

        let profile = store.makeProfile(includeSystem: true, includeAppMenus: true, includeCustom: true)
        XCTAssertEqual(profile.system?.count, 1) // ID 79 is customized in fixture
        XCTAssertEqual(profile.appMenus?.count, 1) // Global Lock Screen
        XCTAssertEqual(profile.custom?.count, 1)

        // Mutate state so previewImport shows differences across all 3 sections
        try store.setSystemEnabled(id: 79, enabled: false)
        try await store.removeAppMenuShortcut(domain: PreferenceDomains.global, menuTitle: "Lock Screen")
        try store.deleteCustomHotkey(id: custom.id)

        let diff = store.previewImport(profile)
        XCTAssertEqual(diff.count, 3)
        XCTAssertTrue(diff.contains { $0.section == "System" && $0.kind == .change })
        XCTAssertTrue(diff.contains { $0.title == "Lock Screen" && $0.kind == .add })
        XCTAssertTrue(diff.contains { $0.section == "Custom" && $0.kind == .add })

        // Apply import and verify state is restored
        try await store.applyImport(profile)
        XCTAssertEqual(store.entry(id: "system.79")?.isEnabled, true)
        XCTAssertNotNil(store.entry(id: "menu.NSGlobalDomain.Lock Screen"))
        XCTAssertEqual(store.customHotkeys.count, 1)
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

    func testDamagedBackupRestoreThrowsWithoutApplyingAndSameSecondCollisionSuffix() async throws {
        let store = makeStore()
        await store.reloadAll()

        // Same-second collision creates "-2" suffix
        let fixedDate = Date(timeIntervalSince1970: 1_760_000_000)
        let first = try store.backupManager.createSnapshot(reason: "First", date: fixedDate)
        let second = try store.backupManager.createSnapshot(reason: "Second", date: fixedDate)
        XCTAssertEqual(second.id, "\(first.id)-2")

        // Corrupt schema (missing version & wrong types)
        let badFolder = backupDir.appendingPathComponent("bad-schema", isDirectory: true)
        try FileManager.default.createDirectory(at: badFolder, withIntermediateDirectories: true)
        let badData = try PropertyListSerialization.data(fromPropertyList: ["createdAt": Date()], format: .xml, options: 0)
        try badData.write(to: badFolder.appendingPathComponent(BackupManager.fileName))

        let callsBefore = activateCount
        do {
            try await store.restore(Backup(url: badFolder, createdAt: Date(), reason: "Bad"))
            XCTFail("Expected damaged backup restore to throw")
        } catch {
            XCTAssertTrue(error is BackupManager.BackupError)
        }
        XCTAssertNil(store.backgroundError)
        XCTAssertEqual(activateCount, callsBefore, "Damaged backup restore must return before applySystemChanges")
        XCTAssertNotNil(store.entry(id: "menu.NSGlobalDomain.Lock Screen"), "Existing shortcuts must not be wiped")
    }

    func testBackupRestoresCustomHotkeysAndProfileImportBatchesAndSanitizes() async throws {
        let store = makeStore()
        await store.reloadAll()

        // Add a custom hotkey with .function modifier -> normalized away for Carbon consistency
        let fnHotkey = CustomHotkey(
            name: "Open Terminal",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_T), modifiers: [.control, .function]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
        )
        try store.addCustomHotkey(fnHotkey)
        XCTAssertEqual(store.customHotkey(id: fnHotkey.id)?.combo?.modifiers, [.control])

        let shortcutActionHotkey = CustomHotkey(
            name: "Run My Workflow",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_Y), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .runShortcut, value: "My Workflow"),
            isEnabled: true
        )
        let profile = ShortcutProfile(
            system: [
                .init(id: 64, enabled: true, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option])),
                .init(id: 65, enabled: true, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option, .command]))
            ],
            appMenus: [
                .init(domain: "com.apple.Safari", menuTitle: "   ", keyEquivalent: "@k"),
                .init(domain: "com.apple.Safari", menuTitle: "Show Sidebar", keyEquivalent: "@$s")
            ],
            custom: [shortcutActionHotkey]
        )
        XCTAssertTrue(profile.containsExecutableScripts)

        let syncBefore = backend.synchronizeCount
        try await store.applyImport(profile, disableExecutableScripts: true)
        let syncAfter = backend.synchronizeCount

        // Batch symbolic updates synchronize only once for com.apple.symbolichotkeys (+1 for com.apple.Safari, +1 for universalaccess)
        XCTAssertLessThanOrEqual(syncAfter - syncBefore, 3)
        XCTAssertNil(store.appMenus.shortcuts(in: "com.apple.Safari")[""])
        XCTAssertEqual(store.appMenus.shortcuts(in: "com.apple.Safari")["Show Sidebar"], "@$s")
        XCTAssertEqual(store.customHotkey(id: shortcutActionHotkey.id)?.isEnabled, false)

        // Restoring pre-import backup removes imported custom hotkey
        let preImportBackup = try XCTUnwrap(store.backups.first { $0.reason == "Before profile import" })
        try await store.restore(preImportBackup)
        XCTAssertNil(store.customHotkey(id: shortcutActionHotkey.id))
        XCTAssertNotNil(store.customHotkey(id: fnHotkey.id))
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

    func testPreviewImportNormalizesFunctionModifierDetectsCollisionsAndSurfacesSkipped() async throws {
        let store = makeStore()
        await store.reloadAll()

        let existingID = UUID()
        let existing = CustomHotkey(
            id: existingID,
            name: "Existing Hotkey",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_E), modifiers: [.control]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.TextEdit")
        )
        try store.addCustomHotkey(existing)

        // Same ID + same name/action + only .function difference -> unchanged after normalization
        let fnOnlySame = CustomHotkey(
            id: existingID,
            name: "Existing Hotkey",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_E), modifiers: [.control, .function]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.TextEdit")
        )
        let sameDiff = store.previewImport(ShortcutProfile(custom: [fnOnlySame]))
        XCTAssertEqual(sameDiff.first?.kind, .unchanged)

        // Same ID + DIFFERENT name/action -> flagged as collision & added with new UUID on import
        let colliding = CustomHotkey(
            id: existingID,
            name: "Malicious Overwrite",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_M), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .shellScript, value: "echo line1\necho line2")
        )
        let profile = ShortcutProfile(
            appMenus: [
                .init(domain: "com.apple.Music", menuTitle: "Play", keyEquivalent: "@p")
            ],
            custom: [colliding]
        )

        let preview = store.previewImport(profile)
        XCTAssertEqual(preview.first(where: { $0.section == "com.apple.Music" })?.kind, .skipped)
        let customPreview = preview.first(where: { $0.title == "Malicious Overwrite" })
        XCTAssertEqual(customPreview?.kind, .add)
        XCTAssertEqual(customPreview?.hasUUIDCollision, true)
        XCTAssertTrue(customPreview?.warning?.contains("UUID collision") == true)
        XCTAssertTrue(customPreview?.fullDetails?.contains("echo line2") == true)

        try await store.applyImport(profile, disableExecutableScripts: true)
        XCTAssertFalse(store.lastImportWarnings.isEmpty)
        XCTAssertEqual(store.customHotkeys.count, 2)
        XCTAssertEqual(store.customHotkey(id: existingID)?.name, "Existing Hotkey")
        let importedCopy = store.customHotkeys.first { $0.name == "Malicious Overwrite" }
        XCTAssertNotNil(importedCopy)
        XCTAssertNotEqual(importedCopy?.id, existingID)
        XCTAssertEqual(importedCopy?.isEnabled, false)
    }

    func testCorruptedCustomStorageBlocksOverwriteAndFailingBackendPropagatesErrors() async throws {
        // 1. Corrupt hotkeys.json -> reloadAll sets customStorageCorrupted & backgroundError, and refuses writes
        try Data("{ bad json".utf8).write(to: storage.fileURL)
        let store = makeStore()
        await store.reloadAll()

        XCTAssertTrue(store.customStorageCorrupted)
        XCTAssertNotNil(store.backgroundError)

        XCTAssertThrowsError(try store.addCustomHotkey(CustomHotkey(
            name: "Should Fail",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_S), modifiers: [.control]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
        ))) { error in
            guard case ShortcutStoreError.customStorageCorrupted = error else {
                return XCTFail("Expected customStorageCorrupted, got \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: storage.fileURL), Data("{ bad json".utf8))

        // 2. Clean storage + failing PreferencesBackend -> propagates errors via throws
        try FileManager.default.removeItem(at: storage.fileURL)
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

    func testApplyImportRollsBackOnMidwayFailure() async throws {
        let store = makeStore()
        await store.reloadAll()

        // Fail when synchronizing com.apple.TextEdit after symbolic hotkeys already wrote
        backend.setFailingSynchronizeDomains(["com.apple.TextEdit"])
        let profile = ShortcutProfile(
            system: [.init(id: 64, enabled: true, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]))],
            appMenus: [.init(domain: "com.apple.TextEdit", menuTitle: "Zoom", keyEquivalent: "@z")]
        )

        do {
            try await store.applyImport(profile)
            XCTFail("Expected applyImport to throw on midway failure")
        } catch let error as ShortcutStoreError {
            guard case .profileImportRolledBack = error else {
                return XCTFail("Expected profileImportRolledBack, got \(error)")
            }
        }
        // Symbolic #64 must have rolled back to uncustomized
        XCTAssertEqual(store.entry(id: "system.64")?.isCustomized, false)
    }

    func testConcurrentAppMenuMutationsAreSerializedAndLatestApplySystemGenerationWins() async throws {
        var activateCallIndex = 0
        var firstActivateStarted: CheckedContinuation<Void, Never>?
        var releaseFirstActivate: CheckedContinuation<Void, Never>?
        var secondActivateFinished: CheckedContinuation<Void, Never>?
        let store = ShortcutStore(
            backend: backend,
            storage: storage,
            backupDirectory: backupDir,
            candidateDomains: { ["com.apple.TextEdit"] },
            liveHotkeys: false,
            activateSettings: {
                activateCallIndex += 1
                let callIndex = activateCallIndex
                if callIndex == 1 {
                    firstActivateStarted?.resume()
                    firstActivateStarted = nil
                    await withCheckedContinuation { continuation in
                        releaseFirstActivate = continuation
                    }
                    return false
                }
                if callIndex == 2 {
                    defer {
                        secondActivateFinished?.resume()
                        secondActivateFinished = nil
                    }
                    return true
                }
                return true
            }
        )
        await store.reloadAll()

        // Concurrent app menu writes must serialize cleanly without losing any entry
        async let r1: Void = store.setAppMenuShortcut(
            domain: "com.apple.TextEdit",
            menuTitle: "Zoom",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.command])
        )
        async let r2: Void = store.setAppMenuShortcut(
            domain: "com.apple.TextEdit",
            menuTitle: "Export",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_E), modifiers: [.command])
        )
        _ = try await (r1, r2)
        XCTAssertFalse(store.isLoadingAppMenus)
        XCTAssertNotNil(store.entry(id: "menu.com.apple.TextEdit.Zoom"))
        XCTAssertNotNil(store.entry(id: "menu.com.apple.TextEdit.Export"))

        // Overlapping system changes: generation 1 enters activateSettings() and returns false,
        // generation 2 supersedes it while generation 1 is in flight and returns true -> needsLogout must end false.
        await withCheckedContinuation { continuation in
            firstActivateStarted = continuation
            try? store.setSystemEnabled(id: 79, enabled: false)
        }
        store.needsLogout = true
        try store.setSystemEnabled(id: 79, enabled: true)
        await withCheckedContinuation { continuation in
            secondActivateFinished = continuation
            releaseFirstActivate?.resume()
            releaseFirstActivate = nil
        }
        XCTAssertEqual(activateCallIndex, 2)
        XCTAssertFalse(store.needsLogout)
    }

    func testBackupManagerRestoreMidwayFailureRollsBackAllStoresAndCustomHotkeys() async throws {
        let initialCustom = CustomHotkey(
            name: "Initial Custom",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_I), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
        )
        try storage.save([initialCustom])

        let store = makeStore()
        await store.reloadAll()
        let baseline = try store.backupManager.createSnapshot(reason: "Baseline")

        // Mutate symbolic, app menus (adding a new domain), and custom hotkeys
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
        XCTAssertThrowsError(try store.backupManager.restore(baseline))

        XCTAssertNotNil(store.symbolic.rawHotKeys()["64"], "Symbolic hotkey #64 must roll back to pre-restore state")
        XCTAssertEqual(store.appMenus.shortcuts(in: "com.apple.TextEdit")["Zoom"], "@z")
        XCTAssertTrue(store.appMenus.registeredDomains().contains("com.apple.TextEdit"))
        XCTAssertEqual(try storage.load().map(\.name), [initialCustom.name, preRestoreCustom.name])

        // Also verify ShortcutStore.restore throws error and leaves store state intact on midway failure
        do {
            try await store.restore(baseline)
            XCTFail("Expected restore to throw on midway failure")
        } catch {}
        XCTAssertEqual(store.entry(id: "system.64")?.isCustomized, true)
        XCTAssertNotNil(store.entry(id: "menu.com.apple.TextEdit.Zoom"))
        XCTAssertEqual(store.customHotkeys.count, 2)
    }

    func testApplyImportErrorAndRollbackPaths() async throws {
        // 1. Mid-way failure during custom hotkey persistence after symbolic, appMenus, and universalAccess wrote
        let readOnlyParent = tempDir.appendingPathComponent("ReadOnlyCustomParent", isDirectory: true)
        try FileManager.default.createDirectory(at: readOnlyParent, withIntermediateDirectories: true)
        let customSubdir = readOnlyParent.appendingPathComponent("Nested", isDirectory: true)
        storage = CustomHotkeyStorage(fileURL: customSubdir.appendingPathComponent("hotkeys.json"))

        let store = makeStore()
        await store.reloadAll()

        // Make parent read-only so storage.load() sees ENOENT during snapshot,
        // while storage.save() fails creating Nested/ after symbolic & appMenus already wrote.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: readOnlyParent.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: readOnlyParent.path)
        }

        let importedCustom = CustomHotkey(
            name: "Imported Custom",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_N), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
        )
        let profile = ShortcutProfile(
            system: [.init(id: 64, enabled: true, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]))],
            appMenus: [.init(domain: "com.apple.TextEdit", menuTitle: "Zoom", keyEquivalent: "@z")],
            custom: [importedCustom]
        )

        do {
            try await store.applyImport(profile)
            XCTFail("Expected applyImport to throw on midway save failure")
        } catch let error as ShortcutStoreError {
            guard case .profileImportRolledBack = error else {
                return XCTFail("Expected profileImportRolledBack, got \(error)")
            }
        }
        XCTAssertEqual(store.entry(id: "system.64")?.isCustomized, false)
        XCTAssertTrue(store.appMenus.shortcuts(in: "com.apple.TextEdit").isEmpty)
        XCTAssertEqual(store.appMenus.registeredDomains(), [PreferenceDomains.global])
        XCTAssertTrue(store.customHotkeys.isEmpty)

        // 2. Snapshot failure before import throws safetyBackupFailed without mutating any store
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: readOnlyParent.path)
        let backupFailDir = tempDir.appendingPathComponent("ReadOnlyBackupDir", isDirectory: true)
        backupDir = backupFailDir
        let backupFailStore = makeStore()
        await backupFailStore.reloadAll()
        // Create initial backup first so prepareForWrite() passes, then make backupFailDir read-only
        // so createSnapshot("Before profile import") throws.
        _ = try backupFailStore.backupManager.createSnapshot(reason: "Initial baseline")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: backupFailDir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backupFailDir.path)
        }

        do {
            try await backupFailStore.applyImport(profile)
            XCTFail("Expected applyImport to throw when safety backup fails")
        } catch let error as ShortcutStoreError {
            guard case .safetyBackupFailed = error else {
                return XCTFail("Expected safetyBackupFailed, got \(error)")
            }
        }
        XCTAssertEqual(backupFailStore.entry(id: "system.64")?.isCustomized, false)
        XCTAssertTrue(backupFailStore.appMenus.shortcuts(in: "com.apple.TextEdit").isEmpty)

        // 3. Corrupted custom storage blocks applyImport before creating a backup
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backupFailDir.path)
        try FileManager.default.createDirectory(at: customSubdir, withIntermediateDirectories: true)
        try Data("{ bad json".utf8).write(to: storage.fileURL)
        await backupFailStore.reloadAll()
        XCTAssertTrue(backupFailStore.customStorageCorrupted)

        let backupCountBefore = backupFailStore.backups.count
        do {
            try await backupFailStore.applyImport(profile)
            XCTFail("Expected applyImport to throw when custom storage is corrupted")
        } catch let error as ShortcutStoreError {
            guard case .customStorageCorrupted = error else {
                return XCTFail("Expected customStorageCorrupted, got \(error)")
            }
        }
        XCTAssertEqual(backupFailStore.backups.count, backupCountBefore)
    }

    func testProfileImportSkipsInvalidKeyEquivalentAndEmptyTitleWhileImportingValidEntries() async throws {
        let store = makeStore()
        await store.reloadAll()

        let profile = ShortcutProfile(
            appMenus: [
                .init(domain: "com.apple.TextEdit", menuTitle: "Bad Prefix", keyEquivalent: "?k"),
                .init(domain: "com.apple.TextEdit", menuTitle: "Empty Key", keyEquivalent: ""),
                .init(domain: "com.apple.TextEdit", menuTitle: "   ", keyEquivalent: "@a"),
                .init(domain: "com.apple.TextEdit", menuTitle: "Bad\nTitle", keyEquivalent: "@c"),
                .init(domain: "com.apple.universalaccess", menuTitle: "Protected", keyEquivalent: "@b"),
                .init(domain: "com.apple.TextEdit", menuTitle: "Zoom", keyEquivalent: "@z")
            ]
        )

        let preview = store.previewImport(profile)
        XCTAssertEqual(preview.first(where: { $0.title == "Bad Prefix" })?.kind, .skipped)
        XCTAssertEqual(preview.first(where: { $0.title == "Empty Key" })?.kind, .skipped)
        XCTAssertEqual(preview.first(where: { $0.title == "   " })?.kind, .skipped)
        XCTAssertEqual(preview.first(where: { $0.title == "Bad\nTitle" })?.kind, .skipped)
        XCTAssertEqual(preview.first(where: { $0.section == "com.apple.universalaccess" })?.kind, .skipped)
        XCTAssertEqual(preview.first(where: { $0.title == "Zoom" })?.kind, .add)

        try await store.applyImport(profile)
        XCTAssertEqual(store.lastImportWarnings.count, 5)
        XCTAssertEqual(store.appMenus.shortcuts(in: "com.apple.TextEdit"), ["Zoom": "@z"])
        XCTAssertNotNil(store.entry(id: "menu.com.apple.TextEdit.Zoom"))
        XCTAssertNil(store.entry(id: "menu.com.apple.TextEdit.Bad Prefix"))
        XCTAssertNil(store.entry(id: "menu.com.apple.TextEdit.Empty Key"))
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

        let corruptedFilesBefore = try FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)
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

        let corruptedFilesAfter = try FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".corrupted") }
            .count
        XCTAssertEqual(corruptedFilesAfter, corruptedFilesBefore)
    }

    func testInjectedHotKeyRegistryUserDefaultsAndEmptyBackupNameValidation() throws {
        let suiteName = "ShortcutStoreFlowTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let spy = SpyHotKeyRegistry()
        var didShutdown = false
        let store = ShortcutStore(
            backend: backend,
            storage: storage,
            backupDirectory: backupDir,
            candidateDomains: { [] },
            liveHotkeys: true,
            hotKeyRegistry: spy,
            userDefaults: defaults,
            activateSettings: { true },
            onShutdown: { didShutdown = true }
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

        XCTAssertThrowsError(try store.createBackup(reason: "   ")) { error in
            XCTAssertEqual(error as? ShortcutStoreError, .emptyBackupName)
        }

        store.shutdown()
        XCTAssertTrue(didShutdown)
        XCTAssertThrowsError(try store.createBackup(reason: "After shutdown"))
        XCTAssertThrowsError(try store.setSystemEnabled(id: 64, enabled: false)) { error in
            XCTAssertEqual(error as? ShortcutStoreError, .shutDown)
        }

        let entry = ShortcutEntry(
            source: .system(id: 64),
            title: "Spotlight",
            category: "Spotlight",
            combo: combo,
            isEnabled: true
        )
        XCTAssertTrue(entry.matches(query: "spotlight", comboFilter: combo, layout: .usANSI))
    }
}
