import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

final class BackupDiffEngineTests: XCTestCase {
    private var tempDir: TemporaryDirectory!

    override func setUpWithError() throws {
        tempDir = try TemporaryDirectory(prefix: "BackupDiffEngineTests")
    }

    override func tearDownWithError() throws {
        tempDir?.cleanup()
    }

    func testDecodePreservesNestedPathsCountsAndNilVsEmptyCustomHotkeys() {
        let layout = KeyboardLayout.usANSI
        let payloadNilCustom = BackupPayload(
            createdAt: Date(),
            reason: "Legacy",
            kind: .automatic,
            symbolicHotKeys: [
                "64": [
                    "enabled": true,
                    "value": ["type": "standard", "parameters": [32, 49, Modifiers.symbolicOption]] as [String: Any]
                ] as [String: Any]
            ],
            appMenus: [
                "com.apple.Safari": ["\u{1b}File\u{1b}Export as PDF…": "@$e", "Reload": "@r"],
                PreferenceDomains.global: ["Lock Screen": "@\u{238b}"]
            ],
            customMenuApps: ["com.apple.Safari", PreferenceDomains.global],
            customHotkeys: nil
        )

        let decodedNil = BackupDiffEngine.decode(payload: payloadNilCustom, layout: layout) { domain in
            domain == PreferenceDomains.global ? "All Applications" : "Safari"
        }
        XCTAssertEqual(decodedNil.customizedSystemCount, 1)
        XCTAssertEqual(decodedNil.appMenuCount, 3)
        XCTAssertEqual(decodedNil.appMenuAppCount, 2)
        XCTAssertNil(decodedNil.customHotkeys)
        XCTAssertNil(decodedNil.customHotkeyCount)
        XCTAssertTrue(decodedNil.appMenuItems.contains { $0.displayTitle == "File ▸ Export as PDF…" })

        let payloadEmptyCustom = BackupPayload(
            createdAt: Date(),
            reason: "Modern empty",
            kind: .manual,
            symbolicHotKeys: nil,
            appMenus: [:],
            customMenuApps: [],
            customHotkeys: []
        )
        let decodedEmpty = BackupDiffEngine.decode(payload: payloadEmptyCustom, layout: layout) { $0 }
        XCTAssertEqual(decodedEmpty.customizedSystemCount, 0)
        XCTAssertEqual(decodedEmpty.customHotkeys, [])
        XCTAssertEqual(decodedEmpty.customHotkeyCount, 0)
    }

    func testDiffDetectsSystemAppMenuAndCustomChanges() {
        let layout = KeyboardLayout.usANSI
        let sharedID = UUID()
        let removedID = UUID()
        let addedID = UUID()

        let baseline = BackupPayload(
            createdAt: Date(),
            reason: "Before",
            kind: .baseline,
            symbolicHotKeys: [
                "79": [
                    "enabled": true,
                    "value": ["type": "standard", "parameters": [65535, 123, Modifiers.symbolicControl | Modifiers.symbolicFunction]] as [String: Any]
                ] as [String: Any],
                "90001": [
                    "enabled": true,
                    "value": ["type": "standard", "parameters": [97, 0, Modifiers.symbolicCommand]] as [String: Any]
                ] as [String: Any]
            ],
            appMenus: [
                "com.apple.Safari": [
                    "\u{1b}File\u{1b}Export…": "@$e",
                    "Close Tab": "@w"
                ]
            ],
            customMenuApps: ["com.apple.Safari"],
            customHotkeys: [
                CustomHotkey(
                    id: sharedID,
                    name: "Build Script",
                    combo: KeyCombo(keyCode: UInt16(kVK_ANSI_B), modifiers: [.control, .option]),
                    action: HotkeyAction(kind: .shellScript, value: "echo v1\necho line2"),
                    isEnabled: true
                ),
                CustomHotkey(
                    id: removedID,
                    name: "Old Hotkey",
                    combo: KeyCombo(keyCode: UInt16(kVK_ANSI_O), modifiers: [.control, .option]),
                    action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder")
                )
            ]
        )

        let target = BackupPayload(
            createdAt: Date(),
            reason: "After",
            kind: .manual,
            symbolicHotKeys: [
                // #64 changed from macOS default (⌘ Space) to ⌥ Space
                "64": [
                    "enabled": true,
                    "value": ["type": "standard", "parameters": [32, 49, Modifiers.symbolicOption]] as [String: Any]
                ] as [String: Any],
                // #79 disabled
                "79": [
                    "enabled": false,
                    "value": ["type": "standard", "parameters": [65535, 123, Modifiers.symbolicControl | Modifiers.symbolicFunction]] as [String: Any]
                ] as [String: Any],
                // Uncatalogued #90002 added, #90001 removed
                "90002": [
                    "enabled": true,
                    "value": ["type": "standard", "parameters": [98, 11, Modifiers.symbolicCommand]] as [String: Any]
                ] as [String: Any]
            ],
            appMenus: [
                "com.apple.Safari": [
                    "\u{1b}File\u{1b}Export…": "~@$e",
                    "Reload Page": "@r"
                ]
            ],
            customMenuApps: ["com.apple.Safari"],
            customHotkeys: [
                CustomHotkey(
                    id: sharedID,
                    name: "Build Script",
                    combo: KeyCombo(keyCode: UInt16(kVK_ANSI_B), modifiers: [.control, .option]),
                    action: HotkeyAction(kind: .shellScript, value: "echo v2\necho line2"),
                    isEnabled: true
                ),
                CustomHotkey(
                    id: addedID,
                    name: "Open Docs",
                    combo: KeyCombo(keyCode: UInt16(kVK_ANSI_D), modifiers: [.control, .option]),
                    action: HotkeyAction(kind: .openURL, value: "https://example.com")
                )
            ]
        )

        let report = BackupDiffEngine.diff(from: baseline, to: target, layout: layout) { domain in
            domain == "com.apple.Safari" ? "Safari" : domain
        }

        XCTAssertNil(report.customHotkeysSkippedReason)
        XCTAssertEqual(report.addedCount, 3)   // #90002, Safari Reload Page, Open Docs
        XCTAssertEqual(report.removedCount, 3) // #90001, Safari Close Tab, Old Hotkey
        XCTAssertEqual(report.changedCount, 4) // #64, #79, Safari File ▸ Export…, Build Script

        let scriptDiff = report.items.first { $0.title == "Build Script" }
        XCTAssertEqual(scriptDiff?.kind, .changed)
        XCTAssertEqual(scriptDiff?.oldDetails, "Shell Script:\necho v1\necho line2")
        XCTAssertEqual(scriptDiff?.newDetails, "Shell Script:\necho v2\necho line2")

        let nestedDiff = report.items.first { $0.title == "File ▸ Export…" }
        XCTAssertEqual(nestedDiff?.kind, .changed)
        XCTAssertEqual(nestedDiff?.scopeLabel, "Safari")
    }

    func testDiffSkipsCustomHotkeysWhenEitherSideIsNilWithoutFalseAddsOrRemoves() {
        let layout = KeyboardLayout.usANSI
        let hk = CustomHotkey(
            name: "Should Not Diff",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
        )

        let nilSide = BackupPayload(
            createdAt: Date(),
            reason: "Legacy",
            symbolicHotKeys: nil,
            appMenus: [:],
            customMenuApps: nil,
            customHotkeys: nil
        )
        let populatedSide = BackupPayload(
            createdAt: Date(),
            reason: "Modern",
            symbolicHotKeys: nil,
            appMenus: [:],
            customMenuApps: nil,
            customHotkeys: [hk]
        )
        let emptySide = BackupPayload(
            createdAt: Date(),
            reason: "Modern Empty",
            symbolicHotKeys: nil,
            appMenus: [:],
            customMenuApps: nil,
            customHotkeys: []
        )

        let nilToPopulated = BackupDiffEngine.diff(from: nilSide, to: populatedSide, layout: layout) { $0 }
        XCTAssertTrue(nilToPopulated.items.isEmpty)
        XCTAssertNotNil(nilToPopulated.customHotkeysSkippedReason)

        let populatedToNil = BackupDiffEngine.diff(from: populatedSide, to: nilSide, layout: layout) { $0 }
        XCTAssertTrue(populatedToNil.items.isEmpty)
        XCTAssertNotNil(populatedToNil.customHotkeysSkippedReason)

        let emptyToPopulated = BackupDiffEngine.diff(from: emptySide, to: populatedSide, layout: layout) { $0 }
        XCTAssertNil(emptyToPopulated.customHotkeysSkippedReason)
        XCTAssertEqual(emptyToPopulated.addedCount, 1)
    }

    @MainActor
    func testDiffSnapshotAgainstCurrentLiveBackupPayload() async throws {
        let backend = InMemoryPreferencesBackend.seededBaseline()
        let store = ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: backend,
            candidateDomains: { ["com.apple.Safari"] }
        )
        await store.reloadAll()

        let baseline = try store.backupManager.createSnapshot(reason: "Start", kind: .baseline)

        try await store.setAppMenuShortcut(
            domain: "com.apple.Safari",
            menuTitle: "Show Inspector",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_I), modifiers: [.command, .option])
        )
        try store.addCustomHotkey(CustomHotkey(
            name: "Live Hotkey",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_L), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
        ))

        let baselinePayload = try store.loadBackupPayload(baseline)
        let livePayload = store.currentLiveBackupPayload()
        let report = BackupDiffEngine.diff(
            from: baselinePayload,
            to: livePayload,
            layout: KeyboardLayout.usANSI,
            appName: InstalledApps.displayName(for:)
        )
        XCTAssertEqual(report.addedCount, 2)
        XCTAssertTrue(report.items.contains { $0.section == .appMenu && $0.title == "Show Inspector" })
        XCTAssertTrue(report.items.contains { $0.section == .custom && $0.title == "Live Hotkey" })
    }
}
