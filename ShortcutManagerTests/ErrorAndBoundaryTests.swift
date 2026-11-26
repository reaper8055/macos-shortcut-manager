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
        XCTAssertThrowsError(try store.setSystemShortcut(
            id: 64,
            combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]),
            enabled: true
        )) { error in
            guard case ShortcutStoreError.safetyBackupFailed = error else {
                return XCTFail("Expected safetyBackupFailed, got \(error)")
            }
        }
        XCTAssertNil(backend.value(forKey: SymbolicHotKeysProvider.key, domain: PreferenceDomains.symbolicHotKeys))

        // 2. Attempt app menu shortcut write -> must fail safely without writing to backend
        do {
            try await store.setAppMenuShortcut(
                domain: PreferenceDomains.global,
                menuTitle: "Test",
                combo: KeyCombo(keyCode: UInt16(kVK_ANSI_T), modifiers: [.command])
            )
            XCTFail("Expected setAppMenuShortcut to throw")
        } catch let error as ShortcutStoreError {
            guard case .safetyBackupFailed = error else {
                return XCTFail("Expected safetyBackupFailed, got \(error)")
            }
        }
        XCTAssertNil(backend.value(forKey: AppMenuShortcutsProvider.key, domain: PreferenceDomains.global))
    }

    @MainActor
    func testActivateSettingsFailureSetsNeedsLogoutBanner() async throws {
        let backend = InMemoryPreferencesBackend()
        let storage = CustomHotkeyStorage(fileURL: tempDir.appendingPathComponent("hotkeys.json"))
        let (activatedStream, activatedContinuation) = AsyncStream<Void>.makeStream()
        let store = ShortcutStore(
            backend: backend,
            storage: storage,
            backupDirectory: tempDir.appendingPathComponent("Backups", isDirectory: true),
            candidateDomains: { [] },
            liveHotkeys: false,
            activateSettings: {
                activatedContinuation.yield()
                activatedContinuation.finish()
                return false // Simulate activateSettings helper failing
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

    @MainActor
    func testActionRunnerOpenURLEdgeCases() async throws {
        // 1. Empty, whitespace, and control characters fail
        for invalid in ["", "   \t ", "https://example.com\npath", "https://example.com\rpath"] {
            if case .failure = ActionRunner.validateOpenURL(invalid) {
                // expected
            } else {
                XCTFail("Expected invalid URL failure for \(invalid.debugDescription)")
            }
        }

        // 2. HTTP(S) without host fails; trimmed HTTP(S) with host succeeds
        for noHost in ["https://", "http:///path", "https://:8080"] {
            if case .failure(let msg) = ActionRunner.validateOpenURL(noHost) {
                XCTAssertEqual(msg, "Invalid HTTP(S) URL")
            } else {
                XCTFail("Expected Invalid HTTP(S) URL for \(noHost)")
            }
        }
        if case .success(let trimmedHTTP) = ActionRunner.validateOpenURL("  http://example.com/docs?q=1  ") {
            XCTAssertEqual(trimmedHTTP.absoluteString, "http://example.com/docs?q=1")
        } else {
            XCTFail("Expected trimmed http URL to succeed")
        }

        // 3. Disallowed schemes are blocked
        for blockedScheme in ["ftp://example.com", "mailto:user@example.com", "tel:+15550100", "ssh://host"] {
            if case .failure(let msg) = ActionRunner.validateOpenURL(blockedScheme) {
                XCTAssertTrue(msg.contains("Blocked URL scheme"))
            } else {
                XCTFail("Expected blocked scheme for \(blockedScheme)")
            }
        }

        // 4. Nested paths inside blocked bundle extensions and blocked script extensions fail
        let appContentsFile = tempDir.appendingPathComponent("Inner.app/Contents/Info.plist")
        let workflowFile = tempDir.appendingPathComponent("Auto.workflow/Contents/document.wflow")
        let scptdFile = tempDir.appendingPathComponent("Script.scptd/Contents/Info.plist")
        for blockedPath in [
            appContentsFile.path,
            workflowFile.path,
            scptdFile.path,
            tempDir.appendingPathComponent("script.py").path,
            tempDir.appendingPathComponent("tool.js").path,
            tempDir.appendingPathComponent("install.pkg").path,
            tempDir.appendingPathComponent("disk.dmg").path
        ] {
            if case .failure = ActionRunner.validateOpenURL(blockedPath) {
                // expected
            } else {
                XCTFail("Expected blocked local path for \(blockedPath)")
            }
        }

        // 5. Safe non-executable document and tilde home path pass validation
        let safeMarkdown = tempDir.appendingPathComponent("readme.md")
        try Data("# Title\n".utf8).write(to: safeMarkdown)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: safeMarkdown.path)
        if case .success(let localURL) = ActionRunner.validateOpenURL(safeMarkdown.path) {
            XCTAssertTrue(localURL.isFileURL)
        } else {
            XCTFail("Expected safe markdown file to pass")
        }
        if case .success(let homeURL) = ActionRunner.validateOpenURL("~") {
            XCTAssertTrue(homeURL.isFileURL)
            XCTAssertEqual(homeURL.path, FileManager.default.homeDirectoryForCurrentUser.path)
        } else {
            XCTFail("Expected tilde home directory to pass")
        }

        // 6. ActionRunner.run surfaces validation messages for invalid openURL and runShortcut
        let badURLRun = await ActionRunner.run(HotkeyAction(kind: .openURL, value: "https://"))
        XCTAssertFalse(badURLRun.success)
        XCTAssertEqual(badURLRun.output, "Invalid HTTP(S) URL")

        let blankShortcut = await ActionRunner.run(HotkeyAction(kind: .runShortcut, value: "   "))
        XCTAssertFalse(blankShortcut.success)
        XCTAssertEqual(blankShortcut.output, "Invalid shortcut name")
    }

    func testProfileCodecRejectsOversizedPayloadAndExcessiveEntryCounts() throws {
        // 1. Oversized payload (> maxProfileBytes) is rejected before decoding
        let oversized = Data(repeating: UInt8(ascii: " "), count: ProfileCodec.maxProfileBytes + 1)
        XCTAssertThrowsError(try ProfileCodec.decode(oversized)) { error in
            guard case ProfileCodec.CodecError.fileTooLarge(let bytes, let maxBytes) = error else {
                return XCTFail("Expected fileTooLarge, got \(error)")
            }
            XCTAssertEqual(bytes, ProfileCodec.maxProfileBytes + 1)
            XCTAssertEqual(maxBytes, ProfileCodec.maxProfileBytes)
        }

        // 2. Profile at exact maxTotalEntries boundary decodes cleanly
        let atLimitItems = (0..<ProfileCodec.maxTotalEntries).map {
            ShortcutProfile.SystemItem(id: $0, name: nil, enabled: true, combo: nil)
        }
        let atLimitData = try ProfileCodec.encode(ShortcutProfile(system: atLimitItems))
        XCTAssertLessThanOrEqual(atLimitData.count, ProfileCodec.maxProfileBytes)
        let decodedAtLimit = try ProfileCodec.decode(atLimitData)
        XCTAssertEqual(decodedAtLimit.system?.count, ProfileCodec.maxTotalEntries)

        // 3. Profile exceeding maxTotalEntries across sections throws tooManyEntries
        let overLimitProfile = ShortcutProfile(
            system: atLimitItems,
            appMenus: [.init(domain: "com.apple.Safari", menuTitle: "Reload", keyEquivalent: "@r")]
        )
        let overLimitData = try ProfileCodec.encode(overLimitProfile)
        XCTAssertThrowsError(try ProfileCodec.decode(overLimitData)) { error in
            guard case ProfileCodec.CodecError.tooManyEntries(let count, let maxCount) = error else {
                return XCTFail("Expected tooManyEntries, got \(error)")
            }
            XCTAssertEqual(count, ProfileCodec.maxTotalEntries + 1)
            XCTAssertEqual(maxCount, ProfileCodec.maxTotalEntries)
        }
    }

    @MainActor
    func testApplyImportAvoidsDuplicateInitialBackupAndShutdownIsIdempotent() async throws {
        let backend = InMemoryPreferencesBackend()
        let storage = CustomHotkeyStorage(fileURL: tempDir.appendingPathComponent("hotkeys.json"))
        let backupDir = tempDir.appendingPathComponent("Backups", isDirectory: true)
        let store = ShortcutStore(
            backend: backend,
            storage: storage,
            backupDirectory: backupDir,
            candidateDomains: { [] },
            liveHotkeys: false,
            activateSettings: { true }
        )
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

        store.shutdown()
        store.shutdown()
    }
}
