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
        symbolic.setShortcut(id: 64, combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option]), enabled: true, layout: layout)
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
    }
}
