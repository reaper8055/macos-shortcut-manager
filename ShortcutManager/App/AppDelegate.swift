import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var coordinator: AppCoordinator?
    @MainActor static var store: ShortcutStore? { coordinator?.store }
    @MainActor static var ui: UIState? { coordinator?.ui }
    @MainActor static var openMainWindowAction: (@MainActor () -> Void)?
    @MainActor static var openSettingsWindowAction: (@MainActor () -> Void)?
    @MainActor private static var pendingShowMainWindow = false
    @MainActor private static var pendingShowSettingsWindow = false

    @MainActor static func registerOpenMainWindowAction(_ action: @escaping @MainActor () -> Void) {
        openMainWindowAction = action
        if pendingShowMainWindow {
            pendingShowMainWindow = false
            showMainWindow(using: action)
        }
    }

    @MainActor static func registerOpenSettingsWindowAction(_ action: @escaping @MainActor () -> Void) {
        openSettingsWindowAction = action
        if pendingShowSettingsWindow {
            pendingShowSettingsWindow = false
            showSettingsWindow(using: action)
        }
    }

    private var menuBarController: MenuBarController?
    private var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !AppEnvironment.isRunningTests else { return }
        NSApp.setActivationPolicy(.regular)
        Self.applyApplicationIcon()
        Self.store?.start()
        if let coordinator = Self.coordinator {
            menuBarController = MenuBarController(coordinator: coordinator)
        }
        if !AppEnvironment.isUITesting {
            CheatSheetController.shared.start {
                AppDelegate.store?.isRecording == true
            }
        }

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { notification in
            let closingWindowID = (notification.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                if let closingWindowID,
                   NSApp.windows.contains(where: {
                       ObjectIdentifier($0) == closingWindowID && SceneID.isMainWindowIdentifier($0.identifier?.rawValue)
                   }) {
                    AppDelegate.ui?.presentedSheet = nil
                }
            }
            // Defer so the closing window is no longer counted as visible.
            DispatchQueue.main.async { MainActor.assumeIsolated { AppDelegate.updateActivationPolicy() } }
        })
        observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppDelegate.updateActivationPolicy() }
        })
        observers.append(center.addObserver(forName: NSWindow.didMiniaturizeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppDelegate.updateActivationPolicy() }
        })
        observers.append(center.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppDelegate.updateActivationPolicy() }
        })
        // Keep key names and parsed app menu shortcuts updated when the keyboard layout changes.
        observers.append(center.addObserver(forName: NSTextInputContext.keyboardSelectionDidChangeNotification,
                                            object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                KeyboardLayout.refreshShared()
                AppDelegate.store?.reloadSystem()
                if let store = AppDelegate.store {
                    Task { await store.reloadAppMenus() }
                }
            }
        })

        // Ensure the main window opens on launch even if window restoration or MenuBarExtra
        // initialization leaves no visible window.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                Self.showMainWindow()
            }
        }
    }

    private func removeObservers() {
        let center = NotificationCenter.default
        for observer in observers {
            center.removeObserver(observer)
        }
        observers.removeAll()
    }

    func applicationWillTerminate(_ notification: Notification) {
        removeObservers()
        menuBarController?.teardown()
        menuBarController = nil
        CheatSheetController.shared.stop()
        Self.store?.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { AppDelegate.showMainWindow() }
        return true
    }

    /// Shows a Dock icon only while a regular window is open (if the user enabled that behaviour and the menu bar icon is visible).
    @MainActor static func updateActivationPolicy() {
        let hasWindow = NSApp.windows.contains { w in
            (w.isVisible || w.isMiniaturized) && !(w is NSPanel) && w.styleMask.contains(.titled) && w.level == .normal
        }
        let hide = UserDefaults.standard.bool(forKey: AppSettingsKey.hideDockIconWhenClosed)
        let showMenuBar = AppSettingsKey.showMenuBarIcon(in: .standard)
        let policy: NSApplication.ActivationPolicy = (hasWindow || !hide || !showMenuBar) ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
            if policy == .regular { applyApplicationIcon() }
        }
    }

    /// Explicitly pushes the selected AppIcon variant to the Dock tile, bypassing stale LaunchServices/IconServices cache.
    @MainActor static func applyApplicationIcon(variant: AppIconVariant? = nil) {
        let resolved = variant ?? AppSettingsKey.iconVariant(in: .standard)
        if let icon = NSImage(named: resolved.appIconImageName) ?? NSImage(named: "AppIcon") {
            NSApp.applicationIconImage = icon
            NSApp.dockTile.display()
        } else if let icnsURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
                  let icon = NSImage(contentsOf: icnsURL) {
            NSApp.applicationIconImage = icon
            NSApp.dockTile.display()
        }
    }

    /// Focuses and deminiaturizes the main window if it is already present.
    @discardableResult
    @MainActor static func focusMainWindowIfPresent() -> Bool {
        guard let window = NSApp.windows.first(where: {
            SceneID.isMainWindowIdentifier($0.identifier?.rawValue) && ($0.isVisible || $0.isMiniaturized)
        }) else {
            return false
        }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        return true
    }

    /// Returns true for standard titled, normal-level non-panel, non-sheet, non-main windows.
    static func isRegularNonMainWindow(
        isPanel: Bool,
        isSheet: Bool,
        hasSheetParent: Bool,
        styleMask: NSWindow.StyleMask,
        level: NSWindow.Level,
        identifier: String?
    ) -> Bool {
        !isPanel
            && !isSheet
            && !hasSheetParent
            && styleMask.contains(.titled)
            && level == .normal
            && !SceneID.isMainWindowIdentifier(identifier)
    }

    @MainActor static func isRegularNonMainWindow(_ window: NSWindow) -> Bool {
        isRegularNonMainWindow(
            isPanel: window is NSPanel,
            isSheet: window.isSheet,
            hasSheetParent: window.sheetParent != nil,
            styleMask: window.styleMask,
            level: window.level,
            identifier: window.identifier?.rawValue
        )
    }

    /// Brings the main window forward, deminiaturizing or opening it via SwiftUI when needed.
    @MainActor static func showMainWindow(using openWindow: (() -> Void)? = nil) {
        NSApp.setActivationPolicy(.regular)
        applyApplicationIcon()
        guard !focusMainWindowIfPresent() else { return }
        let action = openWindow ?? openMainWindowAction
        if let action {
            pendingShowMainWindow = false
            action()
        } else {
            pendingShowMainWindow = true
        }
        NSApp.activate()
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if !focusMainWindowIfPresent() {
                    NSApp.activate()
                }
            }
        }
    }

    /// Opens and activates the Settings window, deminiaturizing and focusing any regular non-main window.
    @MainActor static func showSettingsWindow(using openSettings: (() -> Void)? = nil) {
        NSApp.setActivationPolicy(.regular)
        applyApplicationIcon()
        let action = openSettings ?? openSettingsWindowAction
        if let action {
            pendingShowSettingsWindow = false
            action()
        } else {
            pendingShowSettingsWindow = true
        }
        NSApp.activate()
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                for window in NSApp.windows where (window.isVisible || window.isMiniaturized) && isRegularNonMainWindow(window) {
                    if window.isMiniaturized {
                        window.deminiaturize(nil)
                    }
                    window.makeKeyAndOrderFront(nil)
                }
                NSApp.activate()
            }
        }
    }
}
