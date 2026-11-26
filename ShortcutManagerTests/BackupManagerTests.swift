import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

final class BackupManagerTests: XCTestCase {
    private var tempDir: TemporaryDirectory!

    override func setUpWithError() throws {
        tempDir = try TemporaryDirectory(prefix: "BackupManagerTests")
    }

    override func tearDownWithError() throws {
        tempDir?.cleanup()
    }

    func testBackupAndRestoreReproducesExactOriginalState() throws {
        let backend = InMemoryPreferencesBackend.seededBaseline()
        let symbolic = SymbolicHotKeysProvider(backend: backend)
        let appMenus = AppMenuShortcutsProvider(backend: backend, candidateDomains: { ["com.apple.TextEdit"] })
        let manager = BackupManager(directory: tempDir.appendingPathComponent("Backups", isDirectory: true), symbolic: symbolic, appMenus: appMenus)

        let backup = try XCTUnwrap(try manager.ensureInitialBackup())

        // Mutate both symbolic hotkeys and app menus (including adding a new domain)
        let layout = KeyboardLayout.usANSI
        try symbolic.setShortcut(id: 64, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]), enabled: true, layout: layout)
        try appMenus.set(menuTitle: "Zoom", combo: KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.command, .control]), domain: "com.apple.TextEdit", layout: layout)

        XCTAssertNotNil(symbolic.rawHotKeys()["64"])
        XCTAssertFalse(appMenus.shortcuts(in: "com.apple.TextEdit").isEmpty)

        // Restore original backup
        try manager.restore(backup)

        XCTAssertNil(symbolic.rawHotKeys()["64"])
        XCTAssertNotNil(symbolic.rawHotKeys()["79"])
        XCTAssertTrue(appMenus.shortcuts(in: "com.apple.TextEdit").isEmpty)
        XCTAssertEqual(appMenus.shortcuts(in: PreferenceDomains.global), ["Lock Screen": "@\u{238b}"])
    }

    func testRestoreRollsBackOnMidwayFailure() throws {
        let backend = InMemoryPreferencesBackend.seededBaseline()
        let symbolic = SymbolicHotKeysProvider(backend: backend)
        let appMenus = AppMenuShortcutsProvider(backend: backend, candidateDomains: { ["com.apple.TextEdit"] })
        let customStorage = CustomHotkeyStorage(fileURL: tempDir.appendingPathComponent("hotkeys.json"))
        let originalCustom = CustomHotkey(
            name: "Original Custom",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_O), modifiers: [.control]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
        )
        try customStorage.save([originalCustom])

        let manager = BackupManager(
            directory: tempDir.appendingPathComponent("Backups", isDirectory: true),
            symbolic: symbolic,
            appMenus: appMenus,
            customStorage: customStorage
        )
        let backup = try manager.createSnapshot(reason: "Clean baseline")

        // Mutate live state including custom hotkeys
        let layout = KeyboardLayout.usANSI
        try symbolic.setShortcut(id: 64, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]), enabled: true, layout: layout)
        try appMenus.set(menuTitle: "Zoom", combo: KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.command]), domain: "com.apple.TextEdit", layout: layout)
        let preRestoreCustom = CustomHotkey(
            name: "Pre-Restore Custom",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_P), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.TextEdit")
        )
        try customStorage.save([originalCustom, preRestoreCustom])

        // Inject failure on universalAccess so restore fails mid-way after writing symbolic & TextEdit
        backend.setFailingSynchronizeDomains([PreferenceDomains.universalAccess])
        XCTAssertThrowsError(try manager.restore(backup))

        // Symbolic, TextEdit, and customStorage must be rolled back to pre-restore mutated state
        XCTAssertNotNil(symbolic.rawHotKeys()["64"])
        XCTAssertEqual(appMenus.shortcuts(in: "com.apple.TextEdit")["Zoom"], "@z")
        XCTAssertTrue(appMenus.registeredDomains().contains("com.apple.TextEdit"))
        XCTAssertEqual(try customStorage.load().map(\.name), [originalCustom.name, preRestoreCustom.name])
    }

    func testCreateSnapshotThrowsOnCorruptCustomStorage() throws {
        let backend = InMemoryPreferencesBackend.seededBaseline()
        let symbolic = SymbolicHotKeysProvider(backend: backend)
        let appMenus = AppMenuShortcutsProvider(backend: backend, candidateDomains: { [] })
        let customStorage = CustomHotkeyStorage(fileURL: tempDir.appendingPathComponent("hotkeys.json"))
        let manager = BackupManager(
            directory: tempDir.appendingPathComponent("Backups", isDirectory: true),
            symbolic: symbolic,
            appMenus: appMenus,
            customStorage: customStorage
        )

        try Data("corrupted".utf8).write(to: customStorage.fileURL)
        XCTAssertThrowsError(try manager.createSnapshot(reason: "Should fail"))
    }

    func testCorruptedBackupPlistIsIgnoredAndThrowsOnRestore() throws {
        let backupRoot = tempDir.appendingPathComponent("Backups", isDirectory: true)
        let backupFolder = backupRoot.appendingPathComponent("2026-11-01", isDirectory: true)
        try FileManager.default.createDirectory(at: backupFolder, withIntermediateDirectories: true)
        try Data("not a plist".utf8).write(to: backupFolder.appendingPathComponent(BackupManager.fileName))

        let badSchemaFolder = backupRoot.appendingPathComponent("2026-11-02", isDirectory: true)
        try FileManager.default.createDirectory(at: badSchemaFolder, withIntermediateDirectories: true)
        let badSchemaData = try PropertyListSerialization.data(fromPropertyList: ["createdAt": Date()], format: .xml, options: 0)
        try badSchemaData.write(to: badSchemaFolder.appendingPathComponent(BackupManager.fileName))

        let backend = InMemoryPreferencesBackend()
        let manager = BackupManager(
            directory: backupRoot,
            symbolic: SymbolicHotKeysProvider(backend: backend),
            appMenus: AppMenuShortcutsProvider(backend: backend, candidateDomains: { [] })
        )
        XCTAssertFalse(manager.hasAnyBackup)
        XCTAssertTrue(manager.list().isEmpty)

        let fakeBackup = Backup(url: backupFolder, createdAt: Date(), reason: "Corrupted")
        XCTAssertThrowsMatching(try manager.restore(fakeBackup), as: BackupManager.BackupError.self)
    }

    func testSameSecondCollisionAddsSuffix() throws {
        let backend = InMemoryPreferencesBackend()
        let manager = BackupManager(
            directory: tempDir.appendingPathComponent("Backups", isDirectory: true),
            symbolic: SymbolicHotKeysProvider(backend: backend),
            appMenus: AppMenuShortcutsProvider(backend: backend, candidateDomains: { [] })
        )
        let fixedDate = Date(timeIntervalSince1970: 1_760_000_000)
        let first = try manager.createSnapshot(reason: "First", date: fixedDate)
        let second = try manager.createSnapshot(reason: "Second", date: fixedDate)
        XCTAssertEqual(second.id, "\(first.id)-2")
    }
}
