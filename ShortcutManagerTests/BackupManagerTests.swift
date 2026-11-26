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

    func testRestoreEnforcesDirectoryContainmentAndRejectsInvalidCustomHotkeys() throws {
        let backend = InMemoryPreferencesBackend.seededBaseline()
        let symbolic = SymbolicHotKeysProvider(backend: backend)
        let appMenus = AppMenuShortcutsProvider(backend: backend, candidateDomains: { [] })
        let backupRoot = tempDir.appendingPathComponent("Backups", isDirectory: true)
        let manager = BackupManager(directory: backupRoot, symbolic: symbolic, appMenus: appMenus)

        let valid = try manager.createSnapshot(reason: "Inside")

        // Copy valid backup.plist outside backupRoot to test containment rejection
        let outsideFolder = tempDir.appendingPathComponent("OutsideBackup", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideFolder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: valid.url.appendingPathComponent(BackupManager.fileName),
            to: outsideFolder.appendingPathComponent(BackupManager.fileName)
        )
        let outsideBackup = Backup(url: outsideFolder, createdAt: valid.createdAt, reason: "Escaped")
        XCTAssertThrowsMatching(try manager.restore(outsideBackup), as: BackupManager.BackupError.self)

        // Path traversal / dot backup URL must also be rejected
        let dotBackup = Backup(url: backupRoot.appendingPathComponent("."), createdAt: valid.createdAt, reason: "Dot")
        XCTAssertThrowsMatching(try manager.restore(dotBackup), as: BackupManager.BackupError.self)

        // Backup plist containing invalid CustomHotkey (e.g. empty name or NUL byte) is ignored & rejected
        let badHotkey = CustomHotkey(name: "Bad\0Name", combo: nil, action: HotkeyAction(kind: .shellScript, value: "echo hi"))
        let badCustomData = try JSONEncoder().encode([badHotkey])
        let tamperedFolder = backupRoot.appendingPathComponent("2026-11-03T00-00-00", isDirectory: true)
        try FileManager.default.createDirectory(at: tamperedFolder, withIntermediateDirectories: true)
        let tamperedDict: [String: Any] = [
            "version": 1,
            "createdAt": Date(),
            "reason": "Tampered",
            "appMenus": [String: [String: String]](),
            "customHotkeysData": badCustomData
        ]
        let tamperedPlist = try PropertyListSerialization.data(fromPropertyList: tamperedDict, format: .xml, options: 0)
        try tamperedPlist.write(to: tamperedFolder.appendingPathComponent(BackupManager.fileName))

        XCTAssertFalse(manager.list().contains { $0.id == "2026-11-03T00-00-00" })
        let tamperedBackup = Backup(url: tamperedFolder, createdAt: Date(), reason: "Tampered")
        XCTAssertThrowsMatching(try manager.restore(tamperedBackup), as: BackupManager.BackupError.self)
    }

    func testListEntriesSurfacesCorruptedDirsSkipsDotfilesAndRegularFiles() throws {
        let backupRoot = tempDir.appendingPathComponent("Backups", isDirectory: true)
        let backend = InMemoryPreferencesBackend.seededBaseline()
        let manager = BackupManager(
            directory: backupRoot,
            symbolic: SymbolicHotKeysProvider(backend: backend),
            appMenus: AppMenuShortcutsProvider(backend: backend, candidateDomains: { [] })
        )

        let olderDate = Date(timeIntervalSince1970: 1_760_000_000)
        let corruptDate = Date(timeIntervalSince1970: 1_760_000_060)
        let newerDate = Date(timeIntervalSince1970: 1_760_000_120)

        let validOlder = try manager.createSnapshot(reason: "Older manual", kind: .manual, date: olderDate)
        let validNewer = try manager.createSnapshot(reason: "Newer manual", kind: .manual, date: newerDate)

        // Create a corrupted regular directory
        let damagedFolder = backupRoot.appendingPathComponent("2026-11-04T00-00-00", isDirectory: true)
        try FileManager.default.createDirectory(at: damagedFolder, withIntermediateDirectories: true)
        try Data("not a plist".utf8).write(to: damagedFolder.appendingPathComponent(BackupManager.fileName))
        try FileManager.default.setAttributes([.modificationDate: corruptDate], ofItemAtPath: damagedFolder.path)

        // Create dotfiles, dotdirs, regular files, and a symlink that should all be skipped
        try Data().write(to: backupRoot.appendingPathComponent(".DS_Store"))
        try FileManager.default.createDirectory(at: backupRoot.appendingPathComponent(".hidden-dir", isDirectory: true), withIntermediateDirectories: true)
        try Data("ignore".utf8).write(to: backupRoot.appendingPathComponent("notes.txt"))
        try FileManager.default.createSymbolicLink(
            at: backupRoot.appendingPathComponent("symlink-dir", isDirectory: true),
            withDestinationURL: validNewer.url
        )

        let entries = manager.listEntries()
        XCTAssertEqual(entries.count, 3)
        if case .valid(let first) = entries[0] {
            XCTAssertEqual(first.id, validNewer.id)
        } else {
            XCTFail("Expected newest valid backup first")
        }
        if case .corrupted(let second) = entries[1] {
            XCTAssertEqual(second.id, "2026-11-04T00-00-00")
        } else {
            XCTFail("Expected corrupted backup second by timestamp")
        }
        if case .valid(let third) = entries[2] {
            XCTAssertEqual(third.id, validOlder.id)
        } else {
            XCTFail("Expected older valid backup third")
        }
        XCTAssertEqual(manager.list().map(\.id), [validNewer.id, validOlder.id])
    }

    func testDeleteValidAndCorruptedBackupsAndContainmentChecks() throws {
        let backupRoot = tempDir.appendingPathComponent("Backups", isDirectory: true)
        let backend = InMemoryPreferencesBackend.seededBaseline()
        let manager = BackupManager(
            directory: backupRoot,
            symbolic: SymbolicHotKeysProvider(backend: backend),
            appMenus: AppMenuShortcutsProvider(backend: backend, candidateDomains: { [] })
        )

        let valid = try manager.createSnapshot(reason: "To delete")
        let damagedFolder = backupRoot.appendingPathComponent("damaged-dir", isDirectory: true)
        try FileManager.default.createDirectory(at: damagedFolder, withIntermediateDirectories: true)
        try Data("broken".utf8).write(to: damagedFolder.appendingPathComponent(BackupManager.fileName))
        let corrupted = CorruptedBackup(url: damagedFolder, modifiedAt: Date())

        // Outside-directory, path-traversal, and symlink targets must all be rejected
        let outsideDir = tempDir.appendingPathComponent("Outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        let outsideBackup = Backup(url: outsideDir, createdAt: Date(), reason: "Outside")
        let outsideCorrupted = CorruptedBackup(url: outsideDir, modifiedAt: Date())
        let dotBackup = Backup(url: backupRoot.appendingPathComponent("."), createdAt: Date(), reason: "Dot")
        let traversalBackup = Backup(url: backupRoot.appendingPathComponent("../Outside"), createdAt: Date(), reason: "Traversal")
        let symlinkURL = backupRoot.appendingPathComponent("sym", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: valid.url)
        let symlinkBackup = Backup(url: symlinkURL, createdAt: Date(), reason: "Sym")

        XCTAssertThrowsError(try manager.loadPayload(outsideBackup))
        XCTAssertThrowsError(try manager.loadPayload(dotBackup))
        XCTAssertThrowsError(try manager.loadPayload(symlinkBackup))
        XCTAssertThrowsError(try manager.delete(outsideBackup))
        XCTAssertThrowsError(try manager.delete(dotBackup))
        XCTAssertThrowsError(try manager.delete(traversalBackup))
        XCTAssertThrowsError(try manager.delete(symlinkBackup))
        XCTAssertThrowsError(try manager.deleteCorrupted(outsideCorrupted))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outsideDir.path))

        try manager.delete(valid)
        XCTAssertFalse(FileManager.default.fileExists(atPath: valid.url.path))

        try manager.deleteCorrupted(corrupted)
        XCTAssertFalse(FileManager.default.fileExists(atPath: damagedFolder.path))
        XCTAssertTrue(manager.listEntries().isEmpty)
    }

    func testRetentionPolicyPrunesOlderAutomaticOnlyAndPreservesBaselineAndManual() throws {
        let backupRoot = tempDir.appendingPathComponent("Backups", isDirectory: true)
        let backend = InMemoryPreferencesBackend.seededBaseline()
        let manager = BackupManager(
            directory: backupRoot,
            symbolic: SymbolicHotKeysProvider(backend: backend),
            appMenus: AppMenuShortcutsProvider(backend: backend, candidateDomains: { [] })
        )

        let baseTime = Date(timeIntervalSince1970: 1_760_000_000)
        let baseline = try manager.createSnapshot(
            reason: BackupManager.initialBackupReason,
            kind: .baseline,
            date: baseTime
        )
        let manualOld = try manager.createSnapshot(
            reason: "My manual snapshot 1",
            kind: .manual,
            date: baseTime.addingTimeInterval(10)
        )
        let manualNew = try manager.createSnapshot(
            reason: "Before custom experiment",
            kind: .manual,
            date: baseTime.addingTimeInterval(20)
        )

        var autoBackups: [Backup] = []
        for i in 1...25 {
            let auto = try manager.createSnapshot(
                reason: "Before edit \(i)",
                kind: .automatic,
                date: baseTime.addingTimeInterval(Double(100 + i * 10))
            )
            autoBackups.append(auto)
        }

        let listed = manager.list()
        let automatic = listed.filter { $0.kind == .automatic }
        let baselines = listed.filter { $0.kind == .baseline }
        let manuals = listed.filter { $0.kind == .manual }

        XCTAssertEqual(baselines.map(\.id), [baseline.id], "Original baseline must never be auto-pruned")
        XCTAssertEqual(Set(manuals.map(\.id)), Set([manualOld.id, manualNew.id]), "Manual snapshots must never be auto-pruned")
        XCTAssertEqual(automatic.count, BackupManager.maxAutomaticBackups, "Automatic snapshots must be capped at 20")

        let expectedKeptAutoIDs = Set(autoBackups.suffix(BackupManager.maxAutomaticBackups).map(\.id))
        XCTAssertEqual(Set(automatic.map(\.id)), expectedKeptAutoIDs)
        for pruned in autoBackups.prefix(5) {
            XCTAssertFalse(FileManager.default.fileExists(atPath: pruned.url.path))
        }
    }

    func testEnsureInitialBackupUsesSafetyKindAfterDeletingAllBackupsAndIsDirectoryIsolated() throws {
        let backend = InMemoryPreferencesBackend.seededBaseline()
        let symbolic = SymbolicHotKeysProvider(backend: backend)
        let appMenus = AppMenuShortcutsProvider(backend: backend, candidateDomains: { [] })

        let dirA = tempDir.appendingPathComponent("BackupsA", isDirectory: true)
        let dirB = tempDir.appendingPathComponent("BackupsB", isDirectory: true)
        let managerA = BackupManager(directory: dirA, symbolic: symbolic, appMenus: appMenus)
        let managerB = BackupManager(directory: dirB, symbolic: symbolic, appMenus: appMenus)

        let baselineA = try XCTUnwrap(try managerA.ensureInitialBackup())
        XCTAssertEqual(baselineA.kind, .baseline)
        XCTAssertEqual(baselineA.reason, BackupManager.initialBackupReason)

        // Delete all valid backups in A -> .baseline-recorded stays behind
        try managerA.delete(baselineA)
        XCTAssertFalse(managerA.hasAnyBackup)

        let postDeleteA = try XCTUnwrap(try managerA.ensureInitialBackup())
        XCTAssertEqual(postDeleteA.kind, .automatic)
        XCTAssertEqual(postDeleteA.reason, BackupManager.safetyBackupReason)

        // Separate directory B is unaffected and still creates .baseline first
        let baselineB = try XCTUnwrap(try managerB.ensureInitialBackup())
        XCTAssertEqual(baselineB.kind, .baseline)
        XCTAssertEqual(baselineB.reason, BackupManager.initialBackupReason)
    }

    func testReadValidatedPlistRejectsCorruptAppMenusAndPreservesLegacyKindInference() throws {
        let backupRoot = tempDir.appendingPathComponent("Backups", isDirectory: true)
        let backend = InMemoryPreferencesBackend.seededBaseline()
        let manager = BackupManager(
            directory: backupRoot,
            symbolic: SymbolicHotKeysProvider(backend: backend),
            appMenus: AppMenuShortcutsProvider(backend: backend, candidateDomains: { [] })
        )
        try manager.ensureDirectory()

        // 1. Rejects protected domain, traversal domain, newline title, and bidi title in appMenus
        let invalidAppMenuCases: [[String: [String: String]]] = [
            ["com.apple.universalaccess": ["Lock": "@l"]],
            ["com.apple.Music": ["Play": "@p"]],
            ["../evil": ["Item": "@i"]],
            ["com.apple.Safari.plist": ["Reload": "@r"]],
            ["com.apple.Safari": ["": "@r"]],
            ["com.apple.Safari": ["Line1\nLine2": "@r"]],
            ["com.apple.Safari": ["Bad\u{202E}Title": "@r"]]
        ]
        for (idx, badMenus) in invalidAppMenuCases.enumerated() {
            let folder = backupRoot.appendingPathComponent("invalid-\(idx)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let dict: [String: Any] = [
                "version": 1,
                "createdAt": Date(),
                "reason": "Tampered \(idx)",
                "appMenus": badMenus
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
            try data.write(to: folder.appendingPathComponent(BackupManager.fileName))
        }

        // 2. Rejects unknown "kind" string
        let badKindFolder = backupRoot.appendingPathComponent("bad-kind", isDirectory: true)
        try FileManager.default.createDirectory(at: badKindFolder, withIntermediateDirectories: true)
        let badKindDict: [String: Any] = [
            "version": 1,
            "createdAt": Date(),
            "reason": "Unknown kind",
            "kind": "bogus_kind",
            "appMenus": [String: [String: String]]()
        ]
        try PropertyListSerialization.data(fromPropertyList: badKindDict, format: .xml, options: 0)
            .write(to: badKindFolder.appendingPathComponent(BackupManager.fileName))

        XCTAssertTrue(manager.list().isEmpty)

        // 3. Legacy plist without "kind" infers kind from reason cleanly
        let legacyFolder = backupRoot.appendingPathComponent("2026-11-05T00-00-00", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyFolder, withIntermediateDirectories: true)
        let legacyDict: [String: Any] = [
            "version": 1,
            "createdAt": Date(timeIntervalSince1970: 1_760_000_500),
            "reason": "Before profile import",
            "appMenus": ["com.apple.Safari": ["\u{1b}File\u{1b}Export…": "@$e"]]
        ]
        try PropertyListSerialization.data(fromPropertyList: legacyDict, format: .xml, options: 0)
            .write(to: legacyFolder.appendingPathComponent(BackupManager.fileName))

        let validList = manager.list()
        XCTAssertEqual(validList.count, 1)
        XCTAssertEqual(validList.first?.kind, .automatic)
        let payload = try manager.loadPayload(XCTUnwrap(validList.first))
        XCTAssertNil(payload.customHotkeys)
    }
}
