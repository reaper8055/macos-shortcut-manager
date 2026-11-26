import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

final class BackupAndProfileTests: XCTestCase {
    func testBackupAndRestoreReproducesExactOriginalState() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let initialSymbolic: [String: Any] = [
            "79": [
                "enabled": true,
                "value": ["type": "standard", "parameters": [104, 4, 1179648]] as [String: Any]
            ] as [String: Any]
        ]
        let backend = InMemoryPreferencesBackend([
            PreferenceDomains.symbolicHotKeys: [SymbolicHotKeysProvider.key: initialSymbolic],
            PreferenceDomains.global: [AppMenuShortcutsProvider.key: ["Lock Screen": "@\u{238b}"]],
            PreferenceDomains.universalAccess: [AppMenuShortcutsProvider.customMenuAppsKey: [PreferenceDomains.global]]
        ])

        let symbolic = SymbolicHotKeysProvider(backend: backend)
        let appMenus = AppMenuShortcutsProvider(backend: backend, candidateDomains: { ["com.apple.TextEdit"] })
        let manager = BackupManager(directory: tempDir, symbolic: symbolic, appMenus: appMenus)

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

    func testProfileCodecRoundTrip() throws {
        let profile = ShortcutProfile(
            system: [.init(id: 79, name: "Move left a space", enabled: true, combo: KeyCombo(keyCode: 4, modifiers: [.control, .command]))],
            appMenus: [.init(domain: PreferenceDomains.global, menuTitle: "Lock Screen", keyEquivalent: "@\u{238b}")],
            custom: [CustomHotkey(name: "Terminal", combo: KeyCombo(keyCode: 17, modifiers: [.control, .option]), action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal"))]
        )
        let data = try ProfileCodec.encode(profile)
        let decoded = try ProfileCodec.decode(data)
        XCTAssertEqual(decoded.system, profile.system)
        XCTAssertEqual(decoded.appMenus, profile.appMenus)
        XCTAssertEqual(decoded.custom, profile.custom)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("profile.json")
        try data.write(to: fileURL)
        let decodedFromFile = try ProfileCodec.decode(fileURL: fileURL)
        XCTAssertEqual(decodedFromFile.system, profile.system)
        XCTAssertEqual(decodedFromFile.appMenus, profile.appMenus)
        XCTAssertEqual(decodedFromFile.custom, profile.custom)

        let oversizedURL = tempDir.appendingPathComponent("oversized.json")
        try Data(repeating: UInt8(ascii: " "), count: ProfileCodec.maxProfileBytes + 1).write(to: oversizedURL)
        XCTAssertThrowsError(try ProfileCodec.decode(fileURL: oversizedURL)) { error in
            guard case ProfileCodec.CodecError.fileTooLarge(let bytes, let maxBytes) = error else {
                return XCTFail("Expected fileTooLarge, got \(error)")
            }
            XCTAssertEqual(bytes, ProfileCodec.maxProfileBytes + 1)
            XCTAssertEqual(maxBytes, ProfileCodec.maxProfileBytes)
        }
    }

    func testBackupRestoreRollsBackOnMidwayFailureAndCreateSnapshotFailsOnCorruptCustomStorage() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let backend = InMemoryPreferencesBackend([
            PreferenceDomains.symbolicHotKeys: [
                SymbolicHotKeysProvider.key: [
                    "79": [
                        "enabled": true,
                        "value": ["type": "standard", "parameters": [104, 4, 1179648]] as [String: Any]
                    ] as [String: Any]
                ]
            ],
            PreferenceDomains.global: [AppMenuShortcutsProvider.key: ["Lock Screen": "@\u{238b}"]],
            PreferenceDomains.universalAccess: [AppMenuShortcutsProvider.customMenuAppsKey: [PreferenceDomains.global]]
        ])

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
            directory: tempDir.appendingPathComponent("Backups"),
            symbolic: symbolic,
            appMenus: appMenus,
            customStorage: customStorage
        )
        let backup = try manager.createSnapshot(reason: "Clean baseline")

        // Mutate live state
        let layout = KeyboardLayout.usANSI
        try symbolic.setShortcut(id: 64, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]), enabled: true, layout: layout)
        try appMenus.set(menuTitle: "Zoom", combo: KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.command]), domain: "com.apple.TextEdit", layout: layout)

        // Inject failure on universalAccess so restore fails mid-way after writing symbolic & TextEdit
        backend.setFailingSynchronizeDomains([PreferenceDomains.universalAccess])
        XCTAssertThrowsError(try manager.restore(backup))

        // Symbolic & TextEdit must be rolled back to pre-restore mutated state (64 still present, Zoom still present)
        XCTAssertNotNil(symbolic.rawHotKeys()["64"])
        XCTAssertEqual(appMenus.shortcuts(in: "com.apple.TextEdit")["Zoom"], "@z")

        // Corrupt hotkeys.json -> createSnapshot must throw rather than snapshotting []
        backend.setFailingSynchronizeDomains([])
        try Data("corrupted".utf8).write(to: customStorage.fileURL)
        XCTAssertThrowsError(try manager.createSnapshot(reason: "Should fail"))
    }
}
