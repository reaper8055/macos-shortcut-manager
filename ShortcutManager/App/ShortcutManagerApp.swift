import SwiftUI

enum AppEnvironment {
    /// True when the app is hosting unit tests: skip hotkeys, monitors and other side effects.
    static let isRunningTests: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
        #else
        false
        #endif
    }()

    /// True when launched by XCUITest (`--ui-testing`): uses an isolated in-memory backend and temporary directory.
    static let isUITesting: Bool = {
        #if DEBUG
        CommandLine.arguments.contains("--ui-testing")
        #else
        false
        #endif
    }()
}

@main
struct ShortcutManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var coordinator: AppCoordinator

    init() {
        AppSettingsKey.registerDefaults()
        let coordinator = AppCoordinator(store: AppStoreFactory.makeStore(), ui: UIState())
        _coordinator = State(initialValue: coordinator)
        AppDelegate.coordinator = coordinator
    }

    var body: some Scene {
        Window("Shortcut Manager", id: SceneID.main) {
            MainView()
                .environment(coordinator.store)
                .environment(coordinator.ui)
                .environment(coordinator)
        }
        .defaultSize(width: 1220, height: 740)
        .windowResizability(.contentMinSize)
        .presentedByDefaultIfSupported()
        .commands {
            ShortcutCommands(coordinator: coordinator)
        }

        Settings {
            SettingsView()
                .environment(coordinator.store)
                .environment(coordinator.ui)
                .environment(coordinator)
        }
        .windowResizability(.contentSize)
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
    @Environment(\.openSettings) private var openSettings
    let coordinator: AppCoordinator

    private var store: ShortcutStore { coordinator.store }
    private var ui: UIState { coordinator.ui }

    private func ensureMainWindow() {
        let open = openWindow
        coordinator.showMainWindow(using: { open(id: SceneID.main) })
    }

    var body: some Commands {
        let open = openWindow
        let openSettingsAction = openSettings
        let coordinator = coordinator
        // The guard sits OUTSIDE the Task so registration is scheduled at most once per launch, yet still runs
        // when window restoration leaves zero windows (MainView.onAppear would never fire in that case).
        let _ = {
            if !coordinator.hasRegisteredSceneActions {
                Task { @MainActor in
                    coordinator.registerSceneActions(
                        openMainWindow: { open(id: SceneID.main) },
                        openSettings: { openSettingsAction() }
                    )
                }
            }
        }()
        CommandGroup(replacing: .newItem) {
            Button("New Custom Hotkey…") {
                ensureMainWindow()
                ui.presentNewCustomHotkey()
            }
            .keyboardShortcut("n")
            Button("New App Menu Shortcut…") {
                ensureMainWindow()
                ui.presentNewAppMenuShortcut()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(after: .newItem) {
            Divider()
            Button("Import Profile…") {
                ensureMainWindow()
                guard ui.presentedSheet == nil else { return }
                ProfileFilePanels.importProfile(ui: ui)
            }
            .keyboardShortcut("o")
            Button("Export Profile…") {
                ensureMainWindow()
                guard ui.presentedSheet == nil else { return }
                ui.presentedSheet = .profile(.exportProfile)
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
        }
        CommandGroup(after: .textEditing) {
            Divider()
            Button("Find Shortcuts…") {
                ensureMainWindow()
                ui.searchFocusNonce &+= 1
            }
            .keyboardShortcut("f", modifiers: [.command])
            .disabled(ui.presentedSheet != nil)
        }
        CommandGroup(after: .toolbar) {
            Button(ui.isInspectorPresented ? "Hide Inspector" : "Show Inspector") {
                ensureMainWindow()
                ui.requestSetInspectorPresented(!ui.isInspectorPresented)
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(store.isRecording)
            Divider()
            Button("Reload Shortcuts") { Task { await store.reloadAll() } }
                .keyboardShortcut("r")
            Divider()
            Button(store.customHotkeysPaused ? "Resume Custom Hotkeys" : "Pause Custom Hotkeys") {
                store.customHotkeysPaused.toggle()
            }
            .keyboardShortcut("p", modifiers: [.command, .option])
            .disabled(store.isRecording)
        }
    }
}
