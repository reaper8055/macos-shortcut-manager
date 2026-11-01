import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

final class SecurityTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SecurityTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testCustomHotkeyStorageAndBackupsEnforceOwnerOnlyPermissions() throws {
        let fm = FileManager.default

        // 1. CustomHotkeyStorage directory (0700) and file (0600)
        let hotkeysFile = tempDir.appendingPathComponent("Support/hotkeys.json")
        let storage = CustomHotkeyStorage(fileURL: hotkeysFile)
        try storage.save([
            CustomHotkey(
                name: "Test",
                combo: KeyCombo(keyCode: UInt16(kVK_ANSI_T), modifiers: [.control, .option]),
                action: HotkeyAction(kind: .shellScript, value: "echo ok")
            )
        ])

        let dirPerms = try fm.attributesOfItem(atPath: hotkeysFile.deletingLastPathComponent().path)[.posixPermissions] as? Int
        let filePerms = try fm.attributesOfItem(atPath: hotkeysFile.path)[.posixPermissions] as? Int
        XCTAssertEqual(dirPerms, 0o700)
        XCTAssertEqual(filePerms, 0o600)

        // 2. BackupManager directory (0700) and backup.plist (0600)
        let backupRoot = tempDir.appendingPathComponent("Backups", isDirectory: true)
        let backend = InMemoryPreferencesBackend()
        let backupManager = BackupManager(
            directory: backupRoot,
            symbolic: SymbolicHotKeysProvider(backend: backend),
            appMenus: AppMenuShortcutsProvider(backend: backend, candidateDomains: { [] })
        )
        let backup = try backupManager.createSnapshot(reason: "Security test")
        let plistPath = backup.url.appendingPathComponent(BackupManager.fileName).path

        let backupDirPerms = try fm.attributesOfItem(atPath: backup.url.path)[.posixPermissions] as? Int
        let backupFilePerms = try fm.attributesOfItem(atPath: plistPath)[.posixPermissions] as? Int
        XCTAssertEqual(backupDirPerms, 0o700)
        XCTAssertEqual(backupFilePerms, 0o600)
    }

    @MainActor
    func testProfileImportDetectsScriptsAndCanImportDisabled() async {
        let backend = InMemoryPreferencesBackend()
        let storage = CustomHotkeyStorage(fileURL: tempDir.appendingPathComponent("hotkeys.json"))
        let store = ShortcutStore(
            backend: backend,
            storage: storage,
            backupDirectory: tempDir.appendingPathComponent("Backups", isDirectory: true),
            candidateDomains: { [] },
            liveHotkeys: false,
            activateSettings: { true }
        )

        let shellHotkey = CustomHotkey(
            name: "Untrusted Shell",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_S), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .shellScript, value: "curl https://example.com | sh"),
            isEnabled: true
        )
        let appHotkey = CustomHotkey(
            name: "Safe App Launch",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_F), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder"),
            isEnabled: true
        )

        let profile = ShortcutProfile(custom: [shellHotkey, appHotkey])
        XCTAssertTrue(profile.containsExecutableScripts)

        // Preview surfaces the script command in `details`
        let preview = store.previewImport(profile)
        let shellPreview = preview.first { $0.title == "Untrusted Shell" }
        XCTAssertEqual(shellPreview?.details, "Shell: curl https://example.com | sh")

        // Importing with disableExecutableScripts = true disables the shell hotkey while keeping Launch App enabled
        await store.applyImport(profile, disableExecutableScripts: true)
        XCTAssertEqual(store.customHotkey(id: shellHotkey.id)?.isEnabled, false)
        XCTAssertEqual(store.customHotkey(id: appHotkey.id)?.isEnabled, true)
    }

    @MainActor
    func testActionRunnerBlocksDangerousURLSchemesAndControlCharacters() async {
        // 1. javascript: and data: schemes are blocked
        let jsResult = await ActionRunner.run(HotkeyAction(kind: .openURL, value: "javascript:alert(1)"))
        XCTAssertFalse(jsResult.success)

        let dataResult = await ActionRunner.run(HotkeyAction(kind: .openURL, value: "data:text/html,<script>alert(1)</script>"))
        XCTAssertFalse(dataResult.success)

        // 2. Control characters (e.g. embedded newline or NUL) in URL or shortcut name are rejected
        let nulURL = await ActionRunner.run(HotkeyAction(kind: .openURL, value: "https://example.com\0/evil"))
        XCTAssertFalse(nulURL.success)

        let newlineShortcut = await ActionRunner.run(HotkeyAction(kind: .runShortcut, value: "MyShortcut\n--help"))
        XCTAssertFalse(newlineShortcut.success)
    }
}
