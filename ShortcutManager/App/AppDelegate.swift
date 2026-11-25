import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var store: ShortcutStore?
    @MainActor static var ui: UIState?
    @MainActor static var tempTestDirectory: URL?
    @MainActor static var openMainWindowAction: (@MainActor () -> Void)?

    private var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !AppEnvironment.isRunningTests else { return }
        AppSettingsKey.registerDefaults()
        Self.applyApplicationIcon()
        Self.store?.start()
        if !AppEnvironment.isUITesting {
            CheatSheetController.shared.start()
        }

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { _ in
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
        CheatSheetController.shared.stop()
        Self.store?.shutdown()
        if let dir = Self.tempTestDirectory {
            try? FileManager.default.removeItem(at: dir)
            Self.tempTestDirectory = nil
        }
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
        let showMenuBar = UserDefaults.standard.object(forKey: AppSettingsKey.showMenuBarIcon) as? Bool ?? true
        let policy: NSApplication.ActivationPolicy = (hasWindow || !hide || !showMenuBar) ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
            if policy == .regular { applyApplicationIcon() }
        }
    }

    /// Explicitly pushes the selected AppIcon variant to the Dock tile, bypassing stale LaunchServices/IconServices cache.
    @MainActor static func applyApplicationIcon(variant: AppIconVariant? = nil) {
        let resolved = variant
            ?? AppIconVariant(rawValue: UserDefaults.standard.string(forKey: AppSettingsKey.iconVariant) ?? "")
            ?? .optionA
        if let icon = NSImage(named: resolved.appIconImageName) ?? NSImage(named: "AppIcon") {
            NSApp.applicationIconImage = icon
            NSApp.dockTile.display()
        } else if let icnsURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
                  let icon = NSImage(contentsOf: icnsURL) {
            NSApp.applicationIconImage = icon
            NSApp.dockTile.display()
        }
    }

    /// Brings the main window forward, deminiaturizing or opening it via SwiftUI when needed.
    @MainActor static func showMainWindow(using openWindow: (() -> Void)? = nil) {
        NSApp.setActivationPolicy(.regular)
        applyApplicationIcon()
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            } else if !window.isVisible {
                (openWindow ?? openMainWindowAction)?()
            }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
        } else {
            (openWindow ?? openMainWindowAction)?()
            NSApp.activate()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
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
}
