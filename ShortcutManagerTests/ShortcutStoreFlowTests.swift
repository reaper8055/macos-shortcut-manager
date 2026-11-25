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

    override func setUpWithError() throws {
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

    override func tearDownWithError() throws {
        if let tempDir {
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

    func testCustomHotkeyCRUDAndPersistence() async {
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
        XCTAssertEqual(storage.load().count, 1)

        // 2. Update custom hotkey
        hotkey.name = "Run Echo"
        store.updateCustomHotkey(hotkey)
        XCTAssertEqual(store.customHotkey(id: hotkey.id)?.name, "Run Echo")
        XCTAssertEqual(storage.load().first?.name, "Run Echo")

        // 3. Run action and verify lastActionMessage
        await store.run(hotkey.action)
        XCTAssertEqual(store.lastActionMessage, "✓ hi")

        // 4. Delete custom hotkey
        store.deleteCustomHotkey(id: hotkey.id)
        XCTAssertTrue(store.customHotkeys.isEmpty)
        XCTAssertTrue(storage.load().isEmpty)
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
}
