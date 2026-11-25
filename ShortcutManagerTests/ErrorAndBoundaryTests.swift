import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

final class ErrorAndBoundaryTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ErrorAndBoundaryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            // Restore write permissions in case a test made a subdirectory read-only
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tempDir.path)
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    @MainActor
    func testUnwritableBackupDirectoryBlocksSystemAndAppMenuMutations() async throws {
        let readOnlyParent = tempDir.appendingPathComponent("ReadOnly", isDirectory: true)
        try FileManager.default.createDirectory(at: readOnlyParent, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: readOnlyParent.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: readOnlyParent.path)
        }

        let backupDir = readOnlyParent.appendingPathComponent("Backups", isDirectory: true)
        let backend = InMemoryPreferencesBackend()
        let storage = CustomHotkeyStorage(fileURL: tempDir.appendingPathComponent("hotkeys.json"))
        let store = ShortcutStore(
            backend: backend,
            storage: storage,
            backupDirectory: backupDir,
            candidateDomains: { [] },
            liveHotkeys: false,
            activateSettings: { true }
        )

        // 1. Attempt system shortcut write -> must fail safely without writing to backend
        store.setSystemShortcut(id: 64, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]), enabled: true)
        XCTAssertNotNil(store.lastError)
        XCTAssertNil(backend.value(forKey: SymbolicHotKeysProvider.key, domain: PreferenceDomains.symbolicHotKeys))

        // 2. Attempt app menu shortcut write -> must fail safely without writing to backend
        store.lastError = nil
        let ok = await store.setAppMenuShortcut(
            domain: PreferenceDomains.global,
            menuTitle: "Test",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_T), modifiers: [.command])
        )
        XCTAssertFalse(ok)
        XCTAssertNotNil(store.lastError)
        XCTAssertNil(backend.value(forKey: AppMenuShortcutsProvider.key, domain: PreferenceDomains.global))
    }

    @MainActor
    func testActivateSettingsFailureSetsNeedsLogoutBanner() async {
        let backend = InMemoryPreferencesBackend()
        let storage = CustomHotkeyStorage(fileURL: tempDir.appendingPathComponent("hotkeys.json"))
        let store = ShortcutStore(
            backend: backend,
            storage: storage,
            backupDirectory: tempDir.appendingPathComponent("Backups", isDirectory: true),
            candidateDomains: { [] },
            liveHotkeys: false,
            activateSettings: { false } // Simulate activateSettings helper failing
        )

        XCTAssertFalse(store.needsLogout)
        store.setSystemEnabled(id: 64, enabled: false)

        // Wait briefly for the async Task in applySystemChanges() to complete
        for _ in 0..<20 where !store.needsLogout {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(store.needsLogout)
    }

    func testCorruptedFilesAndUnsupportedProfileVersionHandledGracefully() throws {
        // 1. Missing hotkeys.json returns [], corrupted hotkeys.json throws and quarantines a .corrupted copy
        let missingStorage = CustomHotkeyStorage(fileURL: tempDir.appendingPathComponent("does-not-exist.json"))
        XCTAssertTrue(try missingStorage.load().isEmpty)

        let badHotkeysURL = tempDir.appendingPathComponent("corrupt-hotkeys.json")
        try Data("{ not valid json".utf8).write(to: badHotkeysURL)
        let storage = CustomHotkeyStorage(fileURL: badHotkeysURL)
        XCTAssertThrowsError(try storage.load()) { error in
            XCTAssertTrue(error is CustomHotkeyStorage.StorageError)
        }
        let dirContents = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        XCTAssertTrue(dirContents.contains { $0.hasPrefix("corrupt-hotkeys.json.") && $0.hasSuffix(".corrupted") })

        // 2. Corrupted backup.plist throws BackupError.unreadable and is ignored by hasAnyBackup / list
        let backupFolder = tempDir.appendingPathComponent("Backups/2026-11-01", isDirectory: true)
        try FileManager.default.createDirectory(at: backupFolder, withIntermediateDirectories: true)
        try Data("not a plist".utf8).write(to: backupFolder.appendingPathComponent(BackupManager.fileName))

        let badSchemaFolder = tempDir.appendingPathComponent("Backups/2026-11-02", isDirectory: true)
        try FileManager.default.createDirectory(at: badSchemaFolder, withIntermediateDirectories: true)
        let badSchemaData = try PropertyListSerialization.data(fromPropertyList: ["createdAt": Date()], format: .xml, options: 0)
        try badSchemaData.write(to: badSchemaFolder.appendingPathComponent(BackupManager.fileName))

        let backend = InMemoryPreferencesBackend()
        let manager = BackupManager(
            directory: tempDir.appendingPathComponent("Backups"),
            symbolic: SymbolicHotKeysProvider(backend: backend),
            appMenus: AppMenuShortcutsProvider(backend: backend, candidateDomains: { [] })
        )
        XCTAssertFalse(manager.hasAnyBackup)
        XCTAssertTrue(manager.list().isEmpty)

        let fakeBackup = Backup(url: backupFolder, createdAt: Date(), reason: "Corrupted")
        XCTAssertThrowsError(try manager.restore(fakeBackup)) { error in
            XCTAssertTrue(error is BackupManager.BackupError)
        }

        // 3. Unsupported future profile version throws CodecError.unsupportedVersion
        let futureJSON = """
        {
          "version": 999,
          "exportedAt": "2026-11-01T00:00:00Z"
        }
        """
        XCTAssertThrowsError(try ProfileCodec.decode(Data(futureJSON.utf8))) { error in
            guard case ProfileCodec.CodecError.unsupportedVersion(let v) = error else {
                return XCTFail("Expected unsupportedVersion, got \(error)")
            }
            XCTAssertEqual(v, 999)
        }
    }

    func testAppMenuProviderValidationErrors() {
        let backend = InMemoryPreferencesBackend()
        let provider = AppMenuShortcutsProvider(backend: backend, candidateDomains: { [] })
        let layout = KeyboardLayout.usANSI

        // 1. Empty / whitespace title throws emptyTitle
        let validCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.command])
        XCTAssertThrowsError(try provider.set(menuTitle: "   ", combo: validCombo, domain: PreferenceDomains.global, layout: layout)) { error in
            XCTAssertTrue(error is AppMenuShortcutsProvider.ProviderError)
        }

        // 2. Key with no NSUserKeyEquivalents representation (KeypadClear) throws unencodableCombo
        let unencodable = KeyCombo(keyCode: UInt16(kVK_ANSI_KeypadClear), modifiers: [.command])
        XCTAssertThrowsError(try provider.set(menuTitle: "Clear", combo: unencodable, domain: PreferenceDomains.global, layout: layout)) { error in
            XCTAssertTrue(error is AppMenuShortcutsProvider.ProviderError)
        }
    }

    func testSymbolicParametersBoundaryAndMalformedPlistResilience() {
        // Boundary parameter arrays must never trap or overflow UInt16
        XCTAssertNil(KeyCombo(symbolicParameters: []))
        XCTAssertNil(KeyCombo(symbolicParameters: [65535]))
        XCTAssertNil(KeyCombo(symbolicParameters: [65535, -1, 0]))
        XCTAssertNil(KeyCombo(symbolicParameters: [65535, 65535, 0]))
        XCTAssertNil(KeyCombo(symbolicParameters: [65535, 70000, 0]))
        XCTAssertNil(KeyCombo(symbolicParameters: [65535, Int.max, 0]))

        // Malformed plist entries in AppleSymbolicHotKeys
        let malformed: [String: Any] = [
            "notAnIntKey": "ignored",
            "64": "notADictionary",
            "65": ["enabled": "notABool", "value": ["type": "standard", "parameters": ["bad"]]],
            "79": ["enabled": true, "value": ["type": "standard", "parameters": [65535, -99, 0]]]
        ]
        let backend = InMemoryPreferencesBackend([
            PreferenceDomains.symbolicHotKeys: [SymbolicHotKeysProvider.key: malformed]
        ])
        let entries = SymbolicHotKeysProvider(backend: backend).loadEntries()
        XCTAssertFalse(entries.isEmpty)
        XCTAssertNil(entries.first { $0.source == .system(id: 79) }?.combo)
    }

    func testSubprocessMissingExecutableAndLargeOutputNoDeadlock() async {
        // 1. Missing binary
        let missing = await Subprocess.run(executable: "/nonexistent/binary/path")
        XCTAssertFalse(missing.succeeded)
        XCTAssertEqual(missing.exitCode, -1)

        // 2. Output > 128 KB (exceeds the 64 KB pipe buffer) must not deadlock
        let large = await Subprocess.run(
            executable: "/bin/zsh",
            arguments: ["-c", "dd if=/dev/zero bs=1024 count=200 2>/dev/null | tr '\\0' 'A'"]
        )
        XCTAssertTrue(large.succeeded)
        XCTAssertEqual(large.output.count, 200 * 1024)
    }
}
