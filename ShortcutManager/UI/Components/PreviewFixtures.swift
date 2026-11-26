#if DEBUG
import Carbon.HIToolbox
import Foundation

/// In-memory store and model fixtures for SwiftUI `#Preview` blocks.
@MainActor
enum PreviewFixtures {
    static let sampleCustomHotkey = CustomHotkey(
        id: UUID(uuidString: "11111111-1111-1111-1111-111111111111") ?? UUID(),
        name: "Open Terminal",
        combo: KeyCombo(keyCode: UInt16(kVK_ANSI_T), modifiers: [.command, .option]),
        action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal"),
        isEnabled: true
    )

    static let sampleSystemEntry = ShortcutEntry(
        source: .system(id: 64),
        title: "Show Spotlight search",
        category: "Spotlight",
        combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.command]),
        isEnabled: true,
        isCustomized: true,
        defaultCombo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.command])
    )

    static let sampleAppMenuEntry = ShortcutEntry(
        source: .appMenu(domain: "com.apple.Safari", menuTitle: "Show Web Inspector"),
        title: "Show Web Inspector",
        category: "Safari",
        combo: KeyCombo(keyCode: UInt16(kVK_ANSI_I), modifiers: [.command, .option]),
        isEnabled: true
    )

    static func makeStore(withSampleData: Bool = true) -> ShortcutStore {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShortcutManager-Preview-\(UUID().uuidString)", isDirectory: true)
        let domains: [String: [String: Any]] = withSampleData ? [
            PreferenceDomains.symbolicHotKeys: [
                SymbolicHotKeysProvider.key: [
                    "64": [
                        "enabled": true,
                        "value": ["type": "standard", "parameters": [32, 49, 0x100000]] as [String: Any]
                    ] as [String: Any]
                ]
            ],
            PreferenceDomains.global: [
                AppMenuShortcutsProvider.key: ["Lock Screen": "@\u{238b}"]
            ],
            "com.apple.Safari": [
                AppMenuShortcutsProvider.key: ["Show Web Inspector": "~@i"]
            ],
            PreferenceDomains.universalAccess: [
                AppMenuShortcutsProvider.customMenuAppsKey: [PreferenceDomains.global, "com.apple.Safari"]
            ]
        ] : [:]

        let store = ShortcutStore(
            backend: InMemoryPreferencesBackend(domains),
            storage: CustomHotkeyStorage(fileURL: tempDir.appendingPathComponent("hotkeys.json")),
            backupDirectory: tempDir.appendingPathComponent("Backups", isDirectory: true),
            candidateDomains: { withSampleData ? ["com.apple.Safari"] : [] },
            liveHotkeys: false,
            activateSettings: { true }
        )
        if withSampleData {
            store.reloadSystem()
            try? store.applyCommittedCustomHotkeys([sampleCustomHotkey])
        }
        return store
    }
}
#endif
