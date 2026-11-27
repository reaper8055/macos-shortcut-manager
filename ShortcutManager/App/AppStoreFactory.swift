import Foundation

/// Creates the application's `ShortcutStore`, isolating unit tests, UI tests, and debug screenshot runs.
enum AppStoreFactory {
    @MainActor
    static func makeStore() -> ShortcutStore {
        #if DEBUG
        let isScreenshots = ProcessInfo.processInfo.environment["EXPORT_SCREENSHOTS"] == "1"
        #else
        let isScreenshots = false
        #endif

        guard AppEnvironment.isUITesting || AppEnvironment.isRunningTests || isScreenshots else {
            return ShortcutStore(liveHotkeys: true)
        }

        let runID = UUID().uuidString
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShortcutManager-Test-\(runID)", isDirectory: true)
        let suiteName = "com.grimreaper.ShortcutManager.Test.\(runID)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        if isolatedDefaults !== UserDefaults.standard {
            isolatedDefaults.removePersistentDomain(forName: suiteName)
            AppSettingsKey.registerDefaults(in: isolatedDefaults)
        }

        let (initialDomains, candidateDomains) = fixtureConfiguration(isScreenshots: isScreenshots)
        let backend = InMemoryPreferencesBackend(initialDomains)
        return ShortcutStore(
            backend: backend,
            storage: CustomHotkeyStorage(fileURL: tempRoot.appendingPathComponent("hotkeys.json")),
            backupDirectory: tempRoot.appendingPathComponent("Backups", isDirectory: true),
            candidateDomains: candidateDomains,
            liveHotkeys: false,
            userDefaults: isolatedDefaults,
            activateSettings: { true },
            onShutdown: {
                if isolatedDefaults !== UserDefaults.standard {
                    isolatedDefaults.removePersistentDomain(forName: suiteName)
                }
                try? FileManager.default.removeItem(at: tempRoot)
            }
        )
    }

    private static var uiTestInitialDomains: [String: [String: Any]] {
        guard AppEnvironment.isUITesting else { return [:] }
        return [
            PreferenceDomains.global: [
                AppMenuShortcutsProvider.key: ["Lock Screen": "@\u{238b}"]
            ],
            PreferenceDomains.universalAccess: [
                AppMenuShortcutsProvider.customMenuAppsKey: [PreferenceDomains.global]
            ]
        ]
    }

    private static func fixtureConfiguration(isScreenshots: Bool) -> ([String: [String: Any]], @Sendable () -> [String]) {
        #if DEBUG
        if isScreenshots {
            return (
                [
                    PreferenceDomains.symbolicHotKeys: [
                        SymbolicHotKeysProvider.key: [
                            "184": [
                                "enabled": true,
                                "value": ["type": "standard", "parameters": [53, 23, 0x1A0000]] as [String: Any]
                            ] as [String: Any],
                            "64": [
                                "enabled": true,
                                "value": ["type": "standard", "parameters": [32, 49, 0x100000]] as [String: Any]
                            ] as [String: Any]
                        ]
                    ],
                    PreferenceDomains.global: [
                        AppMenuShortcutsProvider.key: ["Tile Window to Left of Screen": "^~\u{f702}"]
                    ],
                    "com.apple.Safari": [
                        AppMenuShortcutsProvider.key: [
                            "\u{1b}File\u{1b}Export as PDF…": "@$e",
                            "Show Web Inspector": "~@i"
                        ]
                    ],
                    "com.apple.finder": [
                        AppMenuShortcutsProvider.key: ["Show Path Bar": "~@p"]
                    ],
                    PreferenceDomains.universalAccess: [
                        AppMenuShortcutsProvider.customMenuAppsKey: [
                            PreferenceDomains.global,
                            "com.apple.Safari",
                            "com.apple.finder"
                        ]
                    ]
                ],
                { ["com.apple.Safari", "com.apple.finder"] }
            )
        }
        #endif
        return (uiTestInitialDomains, { [] })
    }
}
