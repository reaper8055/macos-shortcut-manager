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

    init() {
        let store: ShortcutStore
        if AppEnvironment.isUITesting {
            let tempRoot = FileManager.default.temporaryDirectory
                .appendingPathComponent("ShortcutManager-UITest-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
            let backend = InMemoryPreferencesBackend([
                PreferenceDomains.global: [
                    AppMenuShortcutsProvider.key: ["Lock Screen": "@\u{238b}"]
                ],
                PreferenceDomains.universalAccess: [
                    AppMenuShortcutsProvider.customMenuAppsKey: [PreferenceDomains.global]
                ]
            ])
            store = ShortcutStore(
                backend: backend,
                storage: CustomHotkeyStorage(fileURL: tempRoot.appendingPathComponent("hotkeys.json")),
                backupDirectory: tempRoot.appendingPathComponent("Backups", isDirectory: true),
                candidateDomains: { [] },
                liveHotkeys: false,
                activateSettings: { true }
            )
        } else {
            store = ShortcutStore(liveHotkeys: !AppEnvironment.isRunningTests)
        }
        _store = State(initialValue: store)
        AppDelegate.store = store
    }

    var body: some Scene {
        Window("Shortcut Manager", id: "main") {
            MainView()
                .environment(store)
                .environment(ui)
        }
        .defaultSize(width: 1150, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Custom Hotkey…") { ui.presentedSheet = .newCustomHotkey }
                    .keyboardShortcut("n")
                Button("New App Menu Shortcut…") { ui.presentedSheet = .newAppMenuShortcut(domain: nil) }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }
            CommandGroup(after: .newItem) {
                Divider()
                Button("Import Profile…") { ProfileFilePanels.importProfile(ui: ui) }
                    .keyboardShortcut("o")
                Button("Export Profile…") { ui.presentedSheet = .exportProfile }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
            }
            CommandGroup(after: .toolbar) {
                Button("Reload Shortcuts") { Task { await store.reloadAll() } }
                    .keyboardShortcut("r")
            }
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
