import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

@MainActor
final class ShortcutStoreImportTests: XCTestCase {
    private var tempDir: TemporaryDirectory!
    private var backend: InMemoryPreferencesBackend!
    private var storage: CustomHotkeyStorage!
    private var backupDir: URL!

    override func setUp() async throws {
        tempDir = try TemporaryDirectory(prefix: "ShortcutStoreImportTests")
        backend = InMemoryPreferencesBackend.seededBaseline()
        storage = CustomHotkeyStorage(fileURL: tempDir.appendingPathComponent("hotkeys.json"))
        backupDir = tempDir.appendingPathComponent("Backups", isDirectory: true)
    }

    override func tearDown() async throws {
        tempDir?.cleanup()
    }

    private func makeStore() -> ShortcutStore {
        ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: backend,
            storage: storage,
            backupDirectory: backupDir,
            candidateDomains: { ["com.apple.TextEdit", "com.apple.Safari"] }
        )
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

    func testApplyImportBatchesBackendSynchronizeAndSanitizes() async throws {
        let store = makeStore()
        await store.reloadAll()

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

    func testPreviewImportNormalizesFunctionModifierToUnchanged() async throws {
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
    }

    func testPreviewImportDetectsUUIDCollisionsAndAppliesNewID() async throws {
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

    func testApplyImportAvoidsDuplicateInitialBackupAndCreatesPreImportSnapshot() async throws {
        let store = ShortcutStore.makeTestStore(in: tempDir.url)
        defer { store.shutdown() }

        let profile = ShortcutProfile(
            appMenus: [.init(domain: "com.apple.Safari", menuTitle: "Show Bookmarks", keyEquivalent: "@$b")]
        )
        try await store.applyImport(profile)
        XCTAssertEqual(store.backups.count, 1, "First write via applyImport must create only one initial backup")

        // Second import when a backup already exists creates a dedicated pre-import snapshot
        try await store.applyImport(profile)
        XCTAssertEqual(store.backups.count, 2)
        XCTAssertTrue(store.backups.contains { $0.reason == "Before profile import" })
    }

    func testApplyImportRollsBackWhenBackendSynchronizeFailsMidway() async throws {
        let store = makeStore()
        await store.reloadAll()

        // Fail when synchronizing com.apple.TextEdit after symbolic hotkeys already wrote
        backend.setFailingSynchronizeDomains(["com.apple.TextEdit"])
        let profile = ShortcutProfile(
            system: [.init(id: 64, enabled: true, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]))],
            appMenus: [.init(domain: "com.apple.TextEdit", menuTitle: "Zoom", keyEquivalent: "@z")]
        )

        await XCTAssertThrowsMatchingAsync(as: ShortcutStoreError.self, "profileImportRolledBack", operation: {
            try await store.applyImport(profile)
        }) {
            if case .profileImportRolledBack = $0 { return true }
            return false
        }
        // Symbolic #64 must have rolled back to uncustomized
        XCTAssertEqual(store.entry(id: "system.64")?.isCustomized, false)
    }

    func testApplyImportRollsBackWhenCustomStorageSaveFailsMidway() async throws {
        let readOnlyParent = tempDir.appendingPathComponent("ReadOnlyCustomParent", isDirectory: true)
        try FileManager.default.createDirectory(at: readOnlyParent, withIntermediateDirectories: true)
        let nestedStorage = CustomHotkeyStorage(
            fileURL: readOnlyParent.appendingPathComponent("Nested/hotkeys.json")
        )
        let store = ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: backend,
            storage: nestedStorage,
            backupDirectory: backupDir,
            candidateDomains: { ["com.apple.TextEdit", "com.apple.Safari"] }
        )
        await store.reloadAll()

        // Make parent read-only so storage.load() sees ENOENT during snapshot,
        // while storage.save() fails creating Nested/ after symbolic & appMenus already wrote.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: readOnlyParent.path)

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

        await XCTAssertThrowsMatchingAsync(as: ShortcutStoreError.self, "profileImportRolledBack", operation: {
            try await store.applyImport(profile)
        }) {
            if case .profileImportRolledBack = $0 { return true }
            return false
        }
        XCTAssertEqual(store.entry(id: "system.64")?.isCustomized, false)
        XCTAssertTrue(store.appMenus.shortcuts(in: "com.apple.TextEdit").isEmpty)
        XCTAssertEqual(store.appMenus.registeredDomains(), [PreferenceDomains.global])
        XCTAssertTrue(store.customHotkeys.isEmpty)
    }

    func testApplyImportThrowsSafetyBackupFailedWithoutMutatingWhenSnapshotFails() async throws {
        let readOnlyBackupDir = tempDir.appendingPathComponent("ReadOnlyBackupDir", isDirectory: true)
        let store = ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: backend,
            storage: storage,
            backupDirectory: readOnlyBackupDir,
            candidateDomains: { ["com.apple.TextEdit", "com.apple.Safari"] }
        )
        await store.reloadAll()

        // Create initial backup first so prepareForWrite() passes, then make readOnlyBackupDir read-only
        // so createSnapshot("Before profile import") throws.
        _ = try store.backupManager.createSnapshot(reason: "Initial baseline")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: readOnlyBackupDir.path)

        let profile = ShortcutProfile(
            system: [.init(id: 64, enabled: true, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]))],
            appMenus: [.init(domain: "com.apple.TextEdit", menuTitle: "Zoom", keyEquivalent: "@z")]
        )

        await XCTAssertThrowsMatchingAsync(as: ShortcutStoreError.self, "safetyBackupFailed", operation: {
            try await store.applyImport(profile)
        }) {
            if case .safetyBackupFailed = $0 { return true }
            return false
        }
        XCTAssertEqual(store.entry(id: "system.64")?.isCustomized, false)
        XCTAssertTrue(store.appMenus.shortcuts(in: "com.apple.TextEdit").isEmpty)
    }

    func testApplyImportThrowsCustomStorageCorruptedBeforeCreatingBackup() async throws {
        let store = makeStore()
        try Data("{ bad json".utf8).write(to: storage.fileURL)
        await store.reloadAll()
        XCTAssertTrue(store.customStorageCorrupted)

        let profile = ShortcutProfile(
            system: [.init(id: 64, enabled: true, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]))]
        )

        let backupCountBefore = store.backups.count
        await XCTAssertThrowsMatchingAsync(as: ShortcutStoreError.self, "customStorageCorrupted", operation: {
            try await store.applyImport(profile)
        }) {
            if case .customStorageCorrupted = $0 { return true }
            return false
        }
        XCTAssertEqual(store.backups.count, backupCountBefore)
    }

    func testApplyImportMergesUntrimmedDuplicateDomains() async throws {
        let store = makeStore()
        await store.reloadAll()

        let profile = ShortcutProfile(
            appMenus: [
                .init(domain: "com.apple.Safari", menuTitle: "Show Bookmarks", keyEquivalent: "@$b"),
                .init(domain: "  com.apple.Safari  ", menuTitle: "Reload Page", keyEquivalent: "@r")
            ]
        )

        try await store.applyImport(profile)
        let safariShortcuts = store.appMenus.shortcuts(in: "com.apple.Safari")
        XCTAssertEqual(safariShortcuts["Show Bookmarks"], "@$b")
        XCTAssertEqual(safariShortcuts["Reload Page"], "@r")
    }

    func testCustomHotkeyMutationsRejectInvalidFieldsWithoutCreatingBackup() async throws {
        let store = makeStore()
        await store.reloadAll()
        XCTAssertTrue(store.backups.isEmpty)

        let invalid = CustomHotkey(
            name: "Bad\u{202E}Name",
            combo: nil,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
        )
        XCTAssertThrowsMatching(try store.addCustomHotkey(invalid), as: ShortcutStoreError.self, "invalidCustomHotkey") {
            if case .invalidCustomHotkey = $0 { return true }
            return false
        }
        XCTAssertThrowsMatching(try store.upsertCustomHotkeys([invalid]), as: ShortcutStoreError.self, "invalidCustomHotkey") {
            if case .invalidCustomHotkey = $0 { return true }
            return false
        }
        XCTAssertTrue(store.backups.isEmpty, "Invalid custom hotkey must fail before creating initial safety backup")

        let valid = CustomHotkey(
            name: "Valid",
            combo: nil,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
        )
        try store.addCustomHotkey(valid)
        var updatedInvalid = valid
        updatedInvalid.action.value = "   "
        XCTAssertThrowsMatching(try store.updateCustomHotkey(updatedInvalid), as: ShortcutStoreError.self, "invalidCustomHotkey") {
            if case .invalidCustomHotkey = $0 { return true }
            return false
        }
        XCTAssertEqual(store.customHotkey(id: valid.id)?.action.value, "com.apple.Finder")
    }
}
