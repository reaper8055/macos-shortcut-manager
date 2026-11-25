import SwiftUI

enum AppEnvironment {
    /// True when the app is hosting unit tests: skip hotkeys, monitors and other side effects.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || NSClassFromString("XCTestCase") != nil

    /// True when launched by XCUITest (`--ui-testing`): uses an isolated in-memory backend and temporary directory.
    static let isUITesting = CommandLine.arguments.contains("--ui-testing")
}

/// Sheets that can be opened from menus / toolbar.
enum PresentedSheet: Identifiable, Hashable {
    case newCustomHotkey
    case newAppMenuShortcut(domain: String?)
    case importProfile(URL)
    case exportProfile

    var id: String {
        switch self {
        case .newCustomHotkey: "newCustom"
        case .newAppMenuShortcut(let d): "newMenu.\(d ?? "")"
        case .importProfile(let url): "import.\(url.path)"
        case .exportProfile: "export"
        }
    }
}

/// UI-only state shared between the main window, menu bar and commands.
@MainActor
@Observable
final class UIState {
    var sidebar: SidebarItem? = .all
    var selectedEntryID: String?
    var presentedSheet: PresentedSheet?
    var searchText = ""
    var comboFilter: KeyCombo?
    var isSettingsWindowKey = false
    var isSettingsSheetPresented = false
}

@main
struct ShortcutManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store: ShortcutStore
    @State private var ui = UIState()
    @AppStorage(AppSettingsKey.showMenuBarIcon) private var showMenuBarIcon = true
    @AppStorage(AppSettingsKey.iconVariant) private var iconVariantRaw = AppIconVariant.optionA.rawValue

    private var activeIconVariant: AppIconVariant {
        AppIconVariant(rawValue: iconVariantRaw) ?? .optionA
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

    init() {
        AppSettingsKey.registerDefaults()
        let store: ShortcutStore
        #if DEBUG
        let isScreenshots = ProcessInfo.processInfo.environment["EXPORT_SCREENSHOTS"] == "1"
        #else
        let isScreenshots = false
        #endif
        if AppEnvironment.isUITesting || AppEnvironment.isRunningTests || isScreenshots {
            let tempRoot = FileManager.default.temporaryDirectory
                .appendingPathComponent("ShortcutManager-Test-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
            AppDelegate.tempTestDirectory = tempRoot
            let initialDomains: [String: [String: Any]]
            let candidateDomains: @Sendable () -> [String]
            #if DEBUG
            if isScreenshots {
                initialDomains = [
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
                ]
                candidateDomains = { ["com.apple.Safari", "com.apple.finder"] }
            } else {
                initialDomains = Self.uiTestInitialDomains
                candidateDomains = { [] }
            }
            #else
            initialDomains = Self.uiTestInitialDomains
            candidateDomains = { [] }
            #endif
            let backend = InMemoryPreferencesBackend(initialDomains)
            store = ShortcutStore(
                backend: backend,
                storage: CustomHotkeyStorage(fileURL: tempRoot.appendingPathComponent("hotkeys.json")),
                backupDirectory: tempRoot.appendingPathComponent("Backups", isDirectory: true),
                candidateDomains: candidateDomains,
                liveHotkeys: false,
                activateSettings: { true }
            )
        } else {
            store = ShortcutStore(liveHotkeys: true)
        }
        let ui = UIState()
        _store = State(initialValue: store)
        _ui = State(initialValue: ui)
        AppDelegate.store = store
        AppDelegate.ui = ui
    }

    var body: some Scene {
        Window("Shortcut Manager", id: "main") {
            MainView()
                .environment(store)
                .environment(ui)
        }
        .defaultSize(width: 1150, height: 720)
        .commands {
            ShortcutCommands(store: store, ui: ui)
        }

        MenuBarExtra("Shortcut Manager", image: activeIconVariant.menuBarImageName, isInserted: $showMenuBarIcon) {
            MenuBarView()
                .environment(store)
                .environment(ui)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(store)
                .environment(ui)
        }
    }
}

private struct ShortcutCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    let store: ShortcutStore
    let ui: UIState

    private func ensureMainWindow() {
        let open = openWindow
        AppDelegate.registerOpenMainWindowAction { open(id: "main") }
        AppDelegate.showMainWindow(using: { open(id: "main") })
    }

    var body: some Commands {
        let open = openWindow
        let _ = Task { @MainActor in
            if AppDelegate.openMainWindowAction == nil {
                AppDelegate.registerOpenMainWindowAction { open(id: "main") }
            }
        }
        CommandGroup(replacing: .newItem) {
            Button("New Custom Hotkey…") {
                ensureMainWindow()
                ui.presentedSheet = .newCustomHotkey
            }
            .keyboardShortcut("n")
            Button("New App Menu Shortcut…") {
                ensureMainWindow()
                ui.presentedSheet = .newAppMenuShortcut(domain: nil)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(after: .newItem) {
            Divider()
            Button("Import Profile…") {
                ensureMainWindow()
                ProfileFilePanels.importProfile(ui: ui)
            }
            .keyboardShortcut("o")
            Button("Export Profile…") {
                ensureMainWindow()
                ui.presentedSheet = .exportProfile
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
        }
        CommandGroup(after: .toolbar) {
            Button("Reload Shortcuts") { Task { await store.reloadAll() } }
                .keyboardShortcut("r")
        }
    }
}
