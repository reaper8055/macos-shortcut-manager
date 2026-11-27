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
        try await store.applyImport(profile, policy: .disableGuarded)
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

        try await store.applyImport(profile)
        XCTAssertFalse(store.lastImportWarnings.isEmpty)
        XCTAssertEqual(store.customHotkeys.count, 2)
        XCTAssertEqual(store.customHotkey(id: existingID)?.name, "Existing Hotkey")
        let importedCopy = store.customHotkeys.first { $0.name == "Malicious Overwrite" }
        XCTAssertNotNil(importedCopy)
        XCTAssertNotEqual(importedCopy?.id, existingID)
        XCTAssertEqual(importedCopy?.isEnabled, false)
        if let newID = importedCopy?.id {
            XCTAssertTrue(store.unreviewedImportedHotkeyIDs.contains(newID))
            XCTAssertEqual(store.lastImportSummary?.disabledByGuardIDs, [newID])
        }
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

        // Importing the exact same profile again has no changes -> creates 0 extra backups
        try await store.applyImport(profile)
        XCTAssertEqual(store.backups.count, 1, "No-op repeat import must not create an extra snapshot")

        // Second import with an actual change when a backup already exists creates a dedicated pre-import snapshot
        let updatedProfile = ShortcutProfile(
            appMenus: [.init(domain: "com.apple.Safari", menuTitle: "Show Bookmarks", keyEquivalent: "@b")]
        )
        try await store.applyImport(updatedProfile)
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

    func testPolicyMatrixPreviewPlanParityAndZeroBackupOnSkipGuarded() async throws {
        let safeDoc = tempDir.appendingPathComponent("notes.txt")
        try Data("hello\n".utf8).write(to: safeDoc)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: safeDoc.path)

        let blockedItem = CustomHotkey(
            name: "Blocked Tool",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_1), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .openURL, value: "/Applications/Safari.app"),
            isEnabled: true
        )
        let shellItem = CustomHotkey(
            name: "Shell",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_2), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .shellScript, value: "echo ok"),
            isEnabled: true
        )
        let appleItem = CustomHotkey(
            name: "AppleScript",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_3), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .appleScript, value: "beep"),
            isEnabled: true
        )
        let shortcutItem = CustomHotkey(
            name: "Shortcut",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_4), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .runShortcut, value: "Daily"),
            isEnabled: true
        )
        let localItem = CustomHotkey(
            name: "Notes",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_5), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .openURL, value: safeDoc.path),
            isEnabled: true
        )
        let webItem = CustomHotkey(
            name: "Web",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_6), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .openURL, value: "https://example.com"),
            isEnabled: true
        )
        let terminalAppItem = CustomHotkey(
            name: "Terminal",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_7), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal"),
            isEnabled: true
        )

        let guardedOnlyProfile = ShortcutProfile(custom: [blockedItem, shellItem, appleItem, shortcutItem, localItem])

        // 1. Script-only .skipGuarded creates 0 backups and 0 disk writes
        let skipStore = makeStore()
        await skipStore.reloadAll()
        let skipPreview = skipStore.previewImport(guardedOnlyProfile, policy: .skipGuarded)
        XCTAssertTrue(skipPreview.allSatisfy { $0.kind == .skipped })
        XCTAssertFalse(ImportProfileSheet.hasApplicableChanges(in: skipPreview))

        try await skipStore.applyImport(guardedOnlyProfile, policy: .skipGuarded, sourceName: "guarded.json")
        XCTAssertTrue(skipStore.backups.isEmpty, "Skip-only import must create 0 backups")
        XCTAssertFalse(FileManager.default.fileExists(atPath: storage.fileURL.path), "Skip-only import must perform 0 disk writes")
        XCTAssertEqual(skipStore.lastImportWarnings.count, 5)
        XCTAssertNil(skipStore.lastImportSummary)

        // 2. Default policy (.disableGuarded) imports guarded disabled, skips blocked, keeps Terminal & Web enabled
        let mixedProfile = ShortcutProfile(custom: [blockedItem, shellItem, appleItem, shortcutItem, localItem, webItem, terminalAppItem])
        let disableStore = ShortcutStore.makeTestStore(
            in: tempDir.appendingPathComponent("DisableStore", isDirectory: true),
            backend: InMemoryPreferencesBackend.seededBaseline()
        )
        await disableStore.reloadAll()

        let disablePreview = disableStore.previewImport(mixedProfile)
        XCTAssertEqual(disablePreview.first(where: { $0.title == "Blocked Tool" })?.kind, .skipped)
        XCTAssertEqual(disablePreview.first(where: { $0.title == "Blocked Tool" })?.risk, .blocked(reason: "Blocked executable, script, or application target"))
        XCTAssertEqual(disablePreview.first(where: { $0.title == "Shell" })?.actionDisplayLabel, "Add (Disabled)")
        XCTAssertEqual(disablePreview.first(where: { $0.title == "Notes" })?.actionDisplayLabel, "Add (Disabled)")
        XCTAssertEqual(disablePreview.first(where: { $0.title == "Web" })?.actionDisplayLabel, "Add")
        XCTAssertEqual(disablePreview.first(where: { $0.title == "Terminal" })?.risk, .safe)

        try await disableStore.applyImport(mixedProfile, sourceName: "mixed.json")
        XCTAssertNil(disableStore.customHotkey(id: blockedItem.id))
        XCTAssertEqual(disableStore.customHotkey(id: shellItem.id)?.isEnabled, false)
        XCTAssertEqual(disableStore.customHotkey(id: appleItem.id)?.isEnabled, false)
        XCTAssertEqual(disableStore.customHotkey(id: shortcutItem.id)?.isEnabled, false)
        XCTAssertEqual(disableStore.customHotkey(id: localItem.id)?.isEnabled, false)
        XCTAssertEqual(disableStore.customHotkey(id: webItem.id)?.isEnabled, true)
        XCTAssertEqual(disableStore.customHotkey(id: terminalAppItem.id)?.isEnabled, true)
        XCTAssertEqual(disableStore.lastImportSummary?.appliedCount, 6)
        XCTAssertEqual(
            Set(disableStore.lastImportSummary?.disabledByGuardIDs ?? []),
            [shellItem.id, appleItem.id, shortcutItem.id, localItem.id]
        )
        XCTAssertEqual(
            disableStore.unreviewedImportedHotkeyIDs,
            [shellItem.id, appleItem.id, shortcutItem.id, localItem.id]
        )

        // Marking reviewed + deleting prunes unreviewedImportedHotkeyIDs
        disableStore.markImportedHotkeyReviewed(shellItem.id)
        XCTAssertFalse(disableStore.unreviewedImportedHotkeyIDs.contains(shellItem.id))
        try disableStore.deleteCustomHotkey(id: appleItem.id)
        XCTAssertFalse(disableStore.unreviewedImportedHotkeyIDs.contains(appleItem.id))

        // 3. .allowGuarded imports guarded items enabled while still blocking .blocked
        let allowStore = ShortcutStore.makeTestStore(
            in: tempDir.appendingPathComponent("AllowStore", isDirectory: true),
            backend: InMemoryPreferencesBackend.seededBaseline()
        )
        await allowStore.reloadAll()
        try await allowStore.applyImport(mixedProfile, policy: .allowGuarded, sourceName: "mixed.json")
        XCTAssertNil(allowStore.customHotkey(id: blockedItem.id))
        XCTAssertEqual(allowStore.customHotkey(id: shellItem.id)?.isEnabled, true)
        XCTAssertEqual(allowStore.customHotkey(id: appleItem.id)?.isEnabled, true)
        XCTAssertEqual(allowStore.customHotkey(id: shortcutItem.id)?.isEnabled, true)
        XCTAssertEqual(allowStore.customHotkey(id: localItem.id)?.isEnabled, true)
        XCTAssertTrue(allowStore.unreviewedImportedHotkeyIDs.isEmpty)
    }

    func testMatchingExistingScriptsIntraProfileDuplicatesAndCollisionPolicies() async throws {
        let store = makeStore()
        await store.reloadAll()

        let identicalScript = CustomHotkey(
            name: "Existing Enabled Script",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_E), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .shellScript, value: "echo keep-me-enabled"),
            isEnabled: true
        )
        let disabledExistingScript = CustomHotkey(
            name: "Existing Disabled Script",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_D), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .shellScript, value: "echo disabled"),
            isEnabled: false
        )
        try store.addCustomHotkey(identicalScript)
        try store.addCustomHotkey(disabledExistingScript)

        // JSON has:
        // - identicalScript (identical -> must stay .unchanged and remain enabled!)
        // - disabledExistingScript with isEnabled: true -> under .disableGuarded becomes .unchanged with "Kept disabled by Script Guard"
        // - intra-profile duplicate UUID pair (dupA followed by dupB sharing dupUUID)
        var jsonDisabledMatchesAfterGuard = disabledExistingScript
        jsonDisabledMatchesAfterGuard.isEnabled = true

        let dupUUID = UUID()
        let dupA = CustomHotkey(
            id: dupUUID,
            name: "First Dup",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_1), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Safari"),
            isEnabled: true
        )
        let dupB = CustomHotkey(
            id: dupUUID,
            name: "Second Dup Script",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_2), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .shellScript, value: "echo collision"),
            isEnabled: true
        )

        let profile = ShortcutProfile(custom: [identicalScript, jsonDisabledMatchesAfterGuard, dupA, dupB])

        // Preview under .disableGuarded
        let disablePreview = store.previewImport(profile, policy: .disableGuarded)
        XCTAssertEqual(disablePreview.count, 4)
        XCTAssertEqual(disablePreview[0].kind, .unchanged)
        XCTAssertEqual(disablePreview[1].kind, .unchanged)
        XCTAssertEqual(disablePreview[1].advisoryNote, "Kept disabled by Script Guard")
        XCTAssertEqual(disablePreview[2].kind, .add)
        XCTAssertFalse(disablePreview[2].hasUUIDCollision)
        XCTAssertEqual(disablePreview[3].kind, .add)
        XCTAssertTrue(disablePreview[3].hasUUIDCollision)
        XCTAssertEqual(disablePreview[3].actionDisplayLabel, "Add (Disabled)")

        // Under .skipGuarded, colliding guarded item dupB must have kind == .skipped and hasUUIDCollision == false
        let skipPreview = store.previewImport(profile, policy: .skipGuarded)
        XCTAssertEqual(skipPreview[3].kind, .skipped)
        XCTAssertFalse(skipPreview[3].hasUUIDCollision)

        try await store.applyImport(profile, policy: .disableGuarded)
        XCTAssertEqual(store.customHotkey(id: identicalScript.id)?.isEnabled, true, "Identical existing enabled script must not be disabled")
        XCTAssertEqual(store.customHotkey(id: disabledExistingScript.id)?.isEnabled, false)
        XCTAssertEqual(store.customHotkeys.count, 4)
        let importedDupB = try XCTUnwrap(store.customHotkeys.first { $0.name == "Second Dup Script" })
        XCTAssertNotEqual(importedDupB.id, dupUUID)
        XCTAssertFalse(importedDupB.isEnabled)
        XCTAssertEqual(store.unreviewedImportedHotkeyIDs, [importedDupB.id])
        XCTAssertEqual(store.lastImportSummary?.disabledByGuardIDs, [importedDupB.id])
    }

    func testBackupAndRestorePreservesEnabledScriptsShortcutsAndLocalFiles() async throws {
        let safeDoc = tempDir.appendingPathComponent("guide.md")
        try Data("# Guide\n".utf8).write(to: safeDoc)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: safeDoc.path)

        let store = makeStore()
        await store.reloadAll()

        let shellHK = CustomHotkey(
            name: "Enabled Shell",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_1), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .shellScript, value: "echo alive"),
            isEnabled: true
        )
        let appleHK = CustomHotkey(
            name: "Enabled AppleScript",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_2), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .appleScript, value: "beep"),
            isEnabled: true
        )
        let shortcutHK = CustomHotkey(
            name: "Enabled Shortcut",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_3), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .runShortcut, value: "Morning Routine"),
            isEnabled: true
        )
        let localHK = CustomHotkey(
            name: "Enabled Local File",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_4), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .openURL, value: safeDoc.path),
            isEnabled: true
        )
        try store.addCustomHotkey(shellHK)
        try store.addCustomHotkey(appleHK)
        try store.addCustomHotkey(shortcutHK)
        try store.addCustomHotkey(localHK)

        try await store.createBackup(reason: "With Enabled Guarded Hotkeys")
        let backup = try XCTUnwrap(store.backups.first { $0.reason == "With Enabled Guarded Hotkeys" })

        try store.deleteCustomHotkey(id: shellHK.id)
        try store.deleteCustomHotkey(id: appleHK.id)
        try store.deleteCustomHotkey(id: shortcutHK.id)
        try store.deleteCustomHotkey(id: localHK.id)
        XCTAssertTrue(store.customHotkeys.isEmpty)

        try await store.restore(backup)
        XCTAssertEqual(store.customHotkey(id: shellHK.id)?.isEnabled, true)
        XCTAssertEqual(store.customHotkey(id: appleHK.id)?.isEnabled, true)
        XCTAssertEqual(store.customHotkey(id: shortcutHK.id)?.isEnabled, true)
        XCTAssertEqual(store.customHotkey(id: localHK.id)?.isEnabled, true)
        XCTAssertTrue(store.unreviewedImportedHotkeyIDs.isEmpty)
    }

    func testLaunchAppFriendlyNameAndMissingAppAdvisoryNote() {
        let installedTerminal = CustomHotkey(
            name: "Open Terminal",
            combo: nil,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal"),
            isEnabled: true
        )
        let missingApp = CustomHotkey(
            name: "Open Missing",
            combo: nil,
            action: HotkeyAction(kind: .launchApp, value: "com.example.MissingApp"),
            isEnabled: true
        )

        let changes = ProfileImportPlanner.preview(
            ShortcutProfile(custom: [installedTerminal, missingApp]),
            systemEntries: [],
            existingAppMenuShortcuts: { _ in [:] },
            customHotkeys: [],
            policy: .disableGuarded,
            layout: .usANSI,
            isAppInstalled: { $0 == "com.apple.Terminal" }
        )

        XCTAssertEqual(changes.count, 2)
        XCTAssertEqual(changes[0].risk, .safe)
        XCTAssertFalse(changes[0].disabledByPolicy)
        XCTAssertNil(changes[0].advisoryNote)

        XCTAssertEqual(changes[1].risk, .safe)
        XCTAssertFalse(changes[1].disabledByPolicy)
        XCTAssertEqual(changes[1].advisoryNote, "Not installed on this Mac")
    }
}
