import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var store: ShortcutStore?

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
        // Keep key names correct when the user switches keyboard layout.
        observers.append(center.addObserver(forName: NSTextInputContext.keyboardSelectionDidChangeNotification,
                                            object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { KeyboardLayout.refreshShared() }
        })
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { AppDelegate.showMainWindow() }
        return true
    }

    /// Shows a Dock icon only while a regular window is open (if the user enabled that behaviour).
    @MainActor static func updateActivationPolicy() {
        let hasWindow = NSApp.windows.contains { w in
            w.isVisible && !(w is NSPanel) && w.styleMask.contains(.titled) && w.level == .normal
        }
        let hide = UserDefaults.standard.bool(forKey: AppSettingsKey.hideDockIconWhenClosed)
        let policy: NSApplication.ActivationPolicy = (hasWindow || !hide) ? .regular : .accessory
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

    /// Brings the main window forward (used when SwiftUI's openWindow isn't available, e.g. Dock reopen).
    @MainActor static func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        applyApplicationIcon()
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate()
    }
}
