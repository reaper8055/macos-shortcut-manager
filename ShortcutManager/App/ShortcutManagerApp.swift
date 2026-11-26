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
        AppSettingsKey.registerDefaults()
        let store = AppStoreFactory.makeStore()
        let ui = UIState()
        _store = State(initialValue: store)
        _ui = State(initialValue: ui)
        AppDelegate.store = store
        AppDelegate.ui = ui
    }

    var body: some Scene {
        Window("Shortcut Manager", id: "main") {
            MainView()
                .frame(minWidth: 1080, minHeight: 560)
                .environment(store)
                .environment(ui)
        }
        .defaultSize(width: 1220, height: 740)
        .windowResizability(.contentMinSize)
        .presentedByDefaultIfSupported()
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

private extension Scene {
    func presentedByDefaultIfSupported() -> some Scene {
        if #available(macOS 15.0, *) {
            return defaultLaunchBehavior(.presented)
        } else {
            return self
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
