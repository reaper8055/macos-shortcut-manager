import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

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

    func testSystemShortcutFullLifecycleAndAutomaticInitialBackup() async {
        let store = makeStore()
        await store.reloadAll()

        XCTAssertTrue(store.backups.isEmpty, "No backup should exist before first write")

        // 1. Rebind system shortcut #64 (Spotlight)
        let newCombo = KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option])
        store.setSystemShortcut(id: 64, combo: newCombo, enabled: true)

        XCTAssertEqual(store.backups.count, 1, "First write must automatically create initial safety backup")
        let entryAfterSet = store.entry(id: "system.64")
        XCTAssertEqual(entryAfterSet?.combo, newCombo)
        XCTAssertEqual(entryAfterSet?.isCustomized, true)
        XCTAssertEqual(entryAfterSet?.isEnabled, true)

        // 2. Disable system shortcut #64
        store.setSystemEnabled(id: 64, enabled: false)
        XCTAssertEqual(store.entry(id: "system.64")?.isEnabled, false)
        XCTAssertEqual(store.entry(id: "system.64")?.combo, newCombo)

        // 3. Reset system shortcut #64 to macOS default
        store.resetSystemShortcut(id: 64)
        let resetEntry = store.entry(id: "system.64")
        XCTAssertEqual(resetEntry?.isCustomized, false)
        XCTAssertEqual(resetEntry?.combo, resetEntry?.defaultCombo)
    }

    func testAppMenuShortcutCreateRenameAndDeleteFlow() async {
        let store = makeStore()
        await store.reloadAll()
        XCTAssertEqual(store.appMenuEntries.count, 1) // Global "Lock Screen"

        // 1. Create a new shortcut in TextEdit
        let zoomCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.control, .command])
        let added = await store.setAppMenuShortcut(
            domain: "com.apple.TextEdit",
            menuTitle: "Zoom",
            combo: zoomCombo
        )
        XCTAssertTrue(added)
        XCTAssertEqual(store.appMenuEntries.count, 2)
        XCTAssertNotNil(store.entry(id: "menu.com.apple.TextEdit.Zoom"))

        // 2. Rename "Zoom" to "Zoom Window" and change key combo
        let newCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_M), modifiers: [.control, .option, .command])
        let renamed = await store.setAppMenuShortcut(
            domain: "com.apple.TextEdit",
            menuTitle: "Zoom Window",
            combo: newCombo,
            replacing: "Zoom"
        )
        XCTAssertTrue(renamed)
        XCTAssertNil(store.entry(id: "menu.com.apple.TextEdit.Zoom"))
        XCTAssertEqual(store.entry(id: "menu.com.apple.TextEdit.Zoom Window")?.combo, newCombo)

        // 3. Delete "Zoom Window"
        await store.removeAppMenuShortcut(domain: "com.apple.TextEdit", menuTitle: "Zoom Window")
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
        store.addCustomHotkey(hotkey)
        XCTAssertEqual(store.customHotkeys.count, 1)
        XCTAssertEqual(try storage.load().count, 1)

        // 2. Update custom hotkey
        hotkey.name = "Run Echo"
        store.updateCustomHotkey(hotkey)
        XCTAssertEqual(store.customHotkey(id: hotkey.id)?.name, "Run Echo")
        XCTAssertEqual(try storage.load().first?.name, "Run Echo")

        // 3. Run action and verify lastActionMessage
        await store.run(hotkey.action)
        XCTAssertEqual(store.lastActionMessage, "✓ hi")

        // 4. Delete custom hotkey
        store.deleteCustomHotkey(id: hotkey.id)
        XCTAssertTrue(store.customHotkeys.isEmpty)
        XCTAssertTrue(try storage.load().isEmpty)
    }

    func testCrossSourceConflictDetectionAndResolution() async {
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
        store.addCustomHotkey(hotkey)

        XCTAssertTrue(store.conflictingIDs.contains("system.79"))
        XCTAssertTrue(store.conflictingIDs.contains("custom.\(hotkey.id.uuidString)"))

        // Disabling the custom hotkey resolves the conflict
        var disabled = hotkey
        disabled.isEnabled = false
        store.updateCustomHotkey(disabled)

        XCTAssertFalse(store.conflictingIDs.contains("system.79"))
        XCTAssertFalse(store.conflictingIDs.contains("custom.\(hotkey.id.uuidString)"))
    }

    func testProfileExportPreviewAndImportFlow() async {
        let store = makeStore()
        await store.reloadAll()

        let customCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_B), modifiers: [.control, .option])
        let custom = CustomHotkey(
            name: "Open Safari",
            combo: customCombo,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Safari")
        )
        store.addCustomHotkey(custom)

        let profile = store.makeProfile(includeSystem: true, includeAppMenus: true, includeCustom: true)
        XCTAssertEqual(profile.system?.count, 1) // ID 79 is customized in fixture
        XCTAssertEqual(profile.appMenus?.count, 1) // Global Lock Screen
        XCTAssertEqual(profile.custom?.count, 1)

        // Mutate state so previewImport shows differences across all 3 sections
        store.setSystemEnabled(id: 79, enabled: false)
        await store.removeAppMenuShortcut(domain: PreferenceDomains.global, menuTitle: "Lock Screen")
        store.deleteCustomHotkey(id: custom.id)

        let diff = store.previewImport(profile)
        XCTAssertEqual(diff.count, 3)
        XCTAssertTrue(diff.contains { $0.section == "System" && $0.kind == .change })
        XCTAssertTrue(diff.contains { $0.title == "Lock Screen" && $0.kind == .add })
        XCTAssertTrue(diff.contains { $0.section == "Custom" && $0.kind == .add })

        // Apply import and verify state is restored
        await store.applyImport(profile)
        XCTAssertEqual(store.entry(id: "system.79")?.isEnabled, true)
        XCTAssertNotNil(store.entry(id: "menu.NSGlobalDomain.Lock Screen"))
        XCTAssertEqual(store.customHotkeys.count, 1)
    }

    func testBackupRestoreFlowRestoresOriginalSettings() async {
        let store = makeStore()
        await store.reloadAll()

        // First mutation creates the "Original settings" backup
        store.setSystemShortcut(id: 64, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.control]), enabled: true)
        _ = await store.setAppMenuShortcut(
            domain: "com.apple.Safari",
            menuTitle: "Show Favorites Bar",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_B), modifiers: [.command, .shift])
        )

        let originalBackup = try! XCTUnwrap(store.backups.last)
        XCTAssertEqual(store.entry(id: "system.64")?.isCustomized, true)
        XCTAssertNotNil(store.entry(id: "menu.com.apple.Safari.Show Favorites Bar"))

        // Restore original backup
        await store.restore(originalBackup)

        XCTAssertEqual(store.entry(id: "system.64")?.isCustomized, false)
        XCTAssertNil(store.entry(id: "menu.com.apple.Safari.Show Favorites Bar"))
        XCTAssertNotNil(store.entry(id: "menu.NSGlobalDomain.Lock Screen"))
    }

    func testAppMenuRenameWithTrailingWhitespacePreservesShortcut() async {
        let store = makeStore()
        await store.reloadAll()

        let zoomCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.control, .command])
        let added = await store.setAppMenuShortcut(domain: "com.apple.TextEdit", menuTitle: "Zoom", combo: zoomCombo)
        XCTAssertTrue(added)

        let updatedCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.control, .option, .command])
        let updated = await store.setAppMenuShortcut(
            domain: "com.apple.TextEdit",
            menuTitle: "Zoom ",
            combo: updatedCombo,
            replacing: "Zoom"
        )
        XCTAssertTrue(updated)
        let entry = store.entry(id: "menu.com.apple.TextEdit.Zoom")
        XCTAssertNotNil(entry)
        XCTAssertEqual(entry?.combo, updatedCombo)
    }

    func testDamagedBackupRestoreSetsErrorWithoutApplyingAndSameSecondCollisionSuffix() async throws {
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
        await store.restore(Backup(url: badFolder, createdAt: Date(), reason: "Bad"))
        XCTAssertNotNil(store.lastError)
        XCTAssertEqual(activateCount, callsBefore, "Damaged backup restore must return before applySystemChanges")
        XCTAssertNotNil(store.entry(id: "menu.NSGlobalDomain.Lock Screen"), "Existing shortcuts must not be wiped")
    }

    func testBackupRestoresCustomHotkeysAndProfileImportBatchesAndSanitizes() async {
        let store = makeStore()
        await store.reloadAll()

        // Add a custom hotkey with .function modifier -> normalized away for Carbon consistency
        let fnHotkey = CustomHotkey(
            name: "Open Terminal",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_T), modifiers: [.control, .function]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
        )
        store.addCustomHotkey(fnHotkey)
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
        await store.applyImport(profile, disableExecutableScripts: true)
        let syncAfter = backend.synchronizeCount

        // Batch symbolic updates synchronize only once for com.apple.symbolichotkeys (+1 for com.apple.Safari, +1 for universalaccess)
        XCTAssertLessThanOrEqual(syncAfter - syncBefore, 3)
        XCTAssertNil(store.appMenus.shortcuts(in: "com.apple.Safari")[""])
        XCTAssertEqual(store.appMenus.shortcuts(in: "com.apple.Safari")["Show Sidebar"], "@$s")
        XCTAssertEqual(store.customHotkey(id: shortcutActionHotkey.id)?.isEnabled, false)

        // Restoring pre-import backup removes imported custom hotkey
        let preImportBackup = try! XCTUnwrap(store.backups.first { $0.reason == "Before profile import" })
        await store.restore(preImportBackup)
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

    func testPreviewImportNormalizesFunctionModifierDetectsCollisionsAndSurfacesSkipped() async {
        let store = makeStore()
        await store.reloadAll()

        let existingID = UUID()
        let existing = CustomHotkey(
            id: existingID,
            name: "Existing Hotkey",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_E), modifiers: [.control]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.TextEdit")
        )
        XCTAssertTrue(store.addCustomHotkey(existing))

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

        let imported = await store.applyImport(profile, disableExecutableScripts: true)
        XCTAssertTrue(imported)
        XCTAssertFalse(store.lastImportWarnings.isEmpty)
        XCTAssertEqual(store.customHotkeys.count, 2)
        XCTAssertEqual(store.customHotkey(id: existingID)?.name, "Existing Hotkey")
        let importedCopy = store.customHotkeys.first { $0.name == "Malicious Overwrite" }
        XCTAssertNotNil(importedCopy)
        XCTAssertNotEqual(importedCopy?.id, existingID)
        XCTAssertEqual(importedCopy?.isEnabled, false)
    }

    func testCorruptedCustomStorageBlocksOverwriteAndFailingBackendPropagatesErrors() async throws {
        // 1. Corrupt hotkeys.json -> reloadAll sets customStorageCorrupted & refuses writes
        try Data("{ bad json".utf8).write(to: storage.fileURL)
        let store = makeStore()
        await store.reloadAll()

        XCTAssertTrue(store.customStorageCorrupted)
        XCTAssertNotNil(store.lastError)

        store.lastError = nil
        let added = store.addCustomHotkey(CustomHotkey(
            name: "Should Fail",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_S), modifiers: [.control]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
        ))
        XCTAssertFalse(added)
        XCTAssertNotNil(store.lastError)
        XCTAssertEqual(try Data(contentsOf: storage.fileURL), Data("{ bad json".utf8))

        // 2. Clean storage + failing PreferencesBackend -> propagates errors & returns false
        try FileManager.default.removeItem(at: storage.fileURL)
        await store.reloadAll()
        XCTAssertFalse(store.customStorageCorrupted)

        backend.setFailingSynchronizeDomains([
            PreferenceDomains.symbolicHotKeys,
            "com.apple.TextEdit"
        ])

        store.lastError = nil
        XCTAssertFalse(store.setSystemShortcut(id: 64, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]), enabled: true))
        XCTAssertNotNil(store.lastError)

        store.lastError = nil
        XCTAssertFalse(store.setSystemEnabled(id: 64, enabled: false))
        XCTAssertNotNil(store.lastError)

        store.lastError = nil
        XCTAssertFalse(store.resetSystemShortcut(id: 64))
        XCTAssertNotNil(store.lastError)

        store.lastError = nil
        let menuSetOK = await store.setAppMenuShortcut(
            domain: "com.apple.TextEdit",
            menuTitle: "Zoom",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.command])
        )
        XCTAssertFalse(menuSetOK)
        XCTAssertNotNil(store.lastError)

        store.lastError = nil
        let menuRemoveOK = await store.removeAppMenuShortcut(domain: "com.apple.TextEdit", menuTitle: "Zoom")
        XCTAssertFalse(menuRemoveOK)
        XCTAssertNotNil(store.lastError)
    }

    func testApplyImportRollsBackOnMidwayFailure() async {
        let store = makeStore()
        await store.reloadAll()

        // Fail when synchronizing com.apple.TextEdit after symbolic hotkeys already wrote
        backend.setFailingSynchronizeDomains(["com.apple.TextEdit"])
        let profile = ShortcutProfile(
            system: [.init(id: 64, enabled: true, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]))],
            appMenus: [.init(domain: "com.apple.TextEdit", menuTitle: "Zoom", keyEquivalent: "@z")]
        )

        let ok = await store.applyImport(profile)
        XCTAssertFalse(ok)
        XCTAssertNotNil(store.lastError)
        // Symbolic #64 must have rolled back to uncustomized
        XCTAssertEqual(store.entry(id: "system.64")?.isCustomized, false)
    }

    func testConcurrentAppMenuMutationsAreSerializedAndLatestApplySystemGenerationWins() async {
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
        async let r1 = store.setAppMenuShortcut(
            domain: "com.apple.TextEdit",
            menuTitle: "Zoom",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.command])
        )
        async let r2 = store.setAppMenuShortcut(
            domain: "com.apple.TextEdit",
            menuTitle: "Export",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_E), modifiers: [.command])
        )
        let results = await [r1, r2]
        XCTAssertEqual(results, [true, true])
        XCTAssertFalse(store.isLoadingAppMenus)
        XCTAssertNotNil(store.entry(id: "menu.com.apple.TextEdit.Zoom"))
        XCTAssertNotNil(store.entry(id: "menu.com.apple.TextEdit.Export"))

        // Overlapping system changes: generation 1 enters activateSettings() and returns false,
        // generation 2 supersedes it while generation 1 is in flight and returns true -> needsLogout must end false.
        await withCheckedContinuation { continuation in
            firstActivateStarted = continuation
            store.setSystemEnabled(id: 79, enabled: false)
        }
        store.needsLogout = true
        store.setSystemEnabled(id: 79, enabled: true)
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
        XCTAssertTrue(store.setSystemShortcut(id: 64, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]), enabled: true))
        let setMenuOK = await store.setAppMenuShortcut(
            domain: "com.apple.TextEdit",
            menuTitle: "Zoom",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.command])
        )
        XCTAssertTrue(setMenuOK)
        let preRestoreCustom = CustomHotkey(
            name: "Pre-Restore Custom",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_P), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.TextEdit")
        )
        XCTAssertTrue(store.addCustomHotkey(preRestoreCustom))

        // Inject failure on universalAccess after symbolic & TextEdit were overwritten
        backend.setFailingSynchronizeDomains([PreferenceDomains.universalAccess])
        XCTAssertThrowsError(try store.backupManager.restore(baseline))

        XCTAssertNotNil(store.symbolic.rawHotKeys()["64"], "Symbolic hotkey #64 must roll back to pre-restore state")
        XCTAssertEqual(store.appMenus.shortcuts(in: "com.apple.TextEdit")["Zoom"], "@z")
        XCTAssertTrue(store.appMenus.registeredDomains().contains("com.apple.TextEdit"))
        XCTAssertEqual(try storage.load().map(\.name), [initialCustom.name, preRestoreCustom.name])

        // Also verify ShortcutStore.restore surfaces error and leaves store state intact on midway failure
        store.lastError = nil
        await store.restore(baseline)
        XCTAssertNotNil(store.lastError)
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

        store.lastError = nil
        let midwayOK = await store.applyImport(profile)
        XCTAssertFalse(midwayOK)
        XCTAssertTrue(store.lastError?.contains("rolled back") == true)
        XCTAssertEqual(store.entry(id: "system.64")?.isCustomized, false)
        XCTAssertTrue(store.appMenus.shortcuts(in: "com.apple.TextEdit").isEmpty)
        XCTAssertEqual(store.appMenus.registeredDomains(), [PreferenceDomains.global])
        XCTAssertTrue(store.customHotkeys.isEmpty)

        // 2. Snapshot failure before import returns false without mutating any store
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

        backupFailStore.lastError = nil
        let snapshotFailOK = await backupFailStore.applyImport(profile)
        XCTAssertFalse(snapshotFailOK)
        XCTAssertEqual(backupFailStore.lastError, "Couldn't create a safety backup, import cancelled.")
        XCTAssertEqual(backupFailStore.entry(id: "system.64")?.isCustomized, false)
        XCTAssertTrue(backupFailStore.appMenus.shortcuts(in: "com.apple.TextEdit").isEmpty)

        // 3. Corrupted custom storage blocks applyImport before creating a backup
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backupFailDir.path)
        try FileManager.default.createDirectory(at: customSubdir, withIntermediateDirectories: true)
        try Data("{ bad json".utf8).write(to: storage.fileURL)
        await backupFailStore.reloadAll()
        XCTAssertTrue(backupFailStore.customStorageCorrupted)

        let backupCountBefore = backupFailStore.backups.count
        backupFailStore.lastError = nil
        let corruptOK = await backupFailStore.applyImport(profile)
        XCTAssertFalse(corruptOK)
        XCTAssertNotNil(backupFailStore.lastError)
        XCTAssertEqual(backupFailStore.backups.count, backupCountBefore)
    }

    func testProfileImportSkipsInvalidKeyEquivalentAndEmptyTitleWhileImportingValidEntries() async {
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

        let ok = await store.applyImport(profile)
        XCTAssertTrue(ok)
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

        // Corrupt hotkeys.json on disk and reload -> store enters corrupted state
        try Data("{ bad json".utf8).write(to: storage.fileURL)
        await store.reloadAll()
        XCTAssertTrue(store.customStorageCorrupted)
        XCTAssertNotNil(store.lastError)

        let corruptedFilesBefore = try FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".corrupted") }
            .count

        // Restoring the valid backup must succeed (creating a pre-restore safety snapshot without re-quarantining),
        // recover customHotkeys, and clear customStorageCorrupted + lastError.
        await store.restore(validBackup)

        XCTAssertFalse(store.customStorageCorrupted)
        XCTAssertNil(store.lastError)
        XCTAssertEqual(store.customHotkeys, [savedHotkey])
        XCTAssertEqual(try storage.load(), [savedHotkey])
        XCTAssertTrue(store.backups.contains { $0.reason == "Before restoring \(validBackup.id)" })

        let corruptedFilesAfter = try FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".corrupted") }
            .count
        XCTAssertEqual(corruptedFilesAfter, corruptedFilesBefore)
    }
}
