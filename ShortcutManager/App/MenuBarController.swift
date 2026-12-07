import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI

/// Manages the menu bar `NSStatusItem` and `NSPopover` so both left-click and right-click
/// open the same `MenuBarView` popover without double-toggle or focus bugs.
@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    static let statusButtonSendActionMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
    /// `.applicationDefined` (with the three dismiss monitors in `installDismissMonitors`) instead of `.transient`.
    ///
    /// The status button sends its action on `leftMouseDown` AND `rightMouseDown`. A `.transient` popover closes
    /// itself on the same mouse-down *before* the button action fires, so clicking the status item (notably with
    /// the right button) while the popover is open would close it and then immediately re-open it: a
    /// double-toggle. With `.applicationDefined` the popover never auto-dismisses, so dismissal is explicit:
    /// a global mouse monitor (clicks in other apps), a local mouse monitor (clicks in our own windows that
    /// exclude the popover, its child windows and the status button, which toggles by itself), and a local
    /// key monitor (Escape while the popover is key). All three are removed when the popover closes.
    static let popoverBehavior: NSPopover.Behavior = .applicationDefined
    static let hostingSizingOptions: NSHostingSizingOptions = [.preferredContentSize]

    private let coordinator: AppCoordinator
    private let userDefaults: UserDefaults
    private let statusBar: NSStatusBar
    private var statusItem: NSStatusItem?
    private let popover: NSPopover
    private var currentIconVariant: AppIconVariant?
    private var defaultsObserver: NSObjectProtocol?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var isTornDown = false

    var isPopoverShown: Bool { popover.isShown }
    var isStatusItemVisible: Bool { statusItem?.isVisible ?? false }
    /// Mirrors `store.customHotkeysPaused` on the status button (dimmed while custom hotkeys are paused).
    var statusButtonAppearsDisabled: Bool { statusItem?.button?.appearsDisabled ?? false }

    /// Convenience for callers (and tests) that only have a store and UI state.
    convenience init(
        store: ShortcutStore,
        ui: UIState,
        userDefaults: UserDefaults = .standard,
        statusBar: NSStatusBar = .system
    ) {
        self.init(
            coordinator: AppCoordinator(store: store, ui: ui),
            userDefaults: userDefaults,
            statusBar: statusBar
        )
    }

    init(
        coordinator: AppCoordinator,
        userDefaults: UserDefaults = .standard,
        statusBar: NSStatusBar = .system
    ) {
        self.coordinator = coordinator
        self.userDefaults = userDefaults
        self.statusBar = statusBar
        self.popover = NSPopover()
        super.init()

        popover.behavior = Self.popoverBehavior
        popover.animates = true
        popover.delegate = self

        let contentView = MenuBarView(onDismiss: { [weak self] in
            self?.closePopover()
        })
        .environment(coordinator.store)
        .environment(coordinator.ui)
        .environment(coordinator)

        let hostingController = NSHostingController(rootView: contentView)
        hostingController.sizingOptions = Self.hostingSizingOptions
        popover.contentViewController = hostingController

        let item = statusBar.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(handleStatusBarButtonClick(_:))
            button.sendAction(on: Self.statusButtonSendActionMask)
            button.setAccessibilityLabel("Shortcut Manager")
            button.toolTip = "Shortcut Manager"
        }
        self.statusItem = item

        applySettingsFromDefaults()
        syncPausedAppearance()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: userDefaults,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applySettingsFromDefaults()
            }
        }
    }

    static func resolvedShowMenuBarIcon(in defaults: UserDefaults = .standard) -> Bool {
        AppSettingsKey.showMenuBarIcon(in: defaults)
    }

    static func menuBarImage(for variant: AppIconVariant) -> NSImage {
        if let named = NSImage(named: variant.menuBarImageName)?.copy() as? NSImage {
            named.isTemplate = true
            return named
        }
        if let fallback = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Shortcut Manager") {
            fallback.isTemplate = true
            return fallback
        }
        return NSImage()
    }

    static func shouldDismissOnLocalMouseDown(
        eventWindow: NSWindow?,
        popoverWindow: NSWindow?,
        statusButtonWindow: NSWindow?,
        pointInStatusButton: NSPoint?,
        statusButtonBounds: NSRect
    ) -> Bool {
        if let statusButtonWindow,
           eventWindow === statusButtonWindow,
           let pointInStatusButton,
           statusButtonBounds.contains(pointInStatusButton) {
            return false
        }
        if let popoverWindow {
            if eventWindow === popoverWindow {
                return false
            }
            if let eventWindow, popoverWindow.childWindows?.contains(where: { $0 === eventWindow }) == true {
                return false
            }
        }
        return true
    }

    static func shouldDismissOnKeyDown(
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags,
        eventWindow: NSWindow?,
        popoverWindow: NSWindow?,
        keyWindow: NSWindow?
    ) -> Bool {
        guard keyCode == UInt16(kVK_Escape) else { return false }
        let relevantMods = modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .function, .numericPad])
        guard relevantMods.isEmpty, let popoverWindow else { return false }
        return eventWindow === popoverWindow || keyWindow === popoverWindow
    }

    func applySettingsFromDefaults() {
        guard !isTornDown, let statusItem else { return }
        let shouldShow = Self.resolvedShowMenuBarIcon(in: userDefaults)
        if statusItem.isVisible != shouldShow {
            statusItem.isVisible = shouldShow
        }
        if !shouldShow && popover.isShown {
            closePopover()
        }

        let variant = AppSettingsKey.iconVariant(in: userDefaults)
        if currentIconVariant != variant {
            currentIconVariant = variant
            statusItem.button?.image = Self.menuBarImage(for: variant)
        }
    }

    /// Keeps `statusItem.button.appearsDisabled` equal to `store.customHotkeysPaused`, re-arming the
    /// observation after every change (`withObservationTracking` fires once, before the new value lands).
    private func syncPausedAppearance() {
        guard !isTornDown else { return }
        let store = coordinator.store
        statusItem?.button?.appearsDisabled = store.customHotkeysPaused
        withObservationTracking {
            _ = store.customHotkeysPaused
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.syncPausedAppearance() }
            }
        }
    }

    @objc private func handleStatusBarButtonClick(_ sender: Any?) {
        togglePopover()
    }

    func togglePopover() {
        if popover.isShown {
            closePopover()
        } else {
            openPopover()
        }
    }

    func openPopover() {
        guard !isTornDown, !popover.isShown else { return }
        guard let statusItem, statusItem.isVisible, let button = statusItem.button else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        installDismissMonitors()
        activatePopoverWindow()
    }

    func closePopover() {
        removeDismissMonitors()
        if popover.isShown {
            popover.close()
        }
    }

    func teardown() {
        guard !isTornDown else { return }
        isTornDown = true
        closePopover()
        removeDismissMonitors()
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
            self.defaultsObserver = nil
        }
        if let statusItem {
            statusBar.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    func popoverDidClose(_ notification: Notification) {
        removeDismissMonitors()
    }

    private func activatePopoverWindow() {
        NSApp.activate()
        popover.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isTornDown, self.popover.isShown else { return }
                NSApp.activate()
                self.popover.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
                self.coordinator.ui.menuBarFocusNonce &+= 1
            }
        }
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            Task { @MainActor in
                self?.closePopover()
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, self.popover.isShown else { return }
                let button = self.statusItem?.button
                let pointInButton = button.map { $0.convert(event.locationInWindow, from: nil) }
                if Self.shouldDismissOnLocalMouseDown(
                    eventWindow: event.window,
                    popoverWindow: self.popover.contentViewController?.view.window,
                    statusButtonWindow: button?.window,
                    pointInStatusButton: pointInButton,
                    statusButtonBounds: button?.bounds ?? .zero
                ) {
                    self.closePopover()
                }
            }
            return event
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            let shouldConsume = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.popover.isShown else { return false }
                let shouldClose = Self.shouldDismissOnKeyDown(
                    keyCode: event.keyCode,
                    modifierFlags: event.modifierFlags,
                    eventWindow: event.window,
                    popoverWindow: self.popover.contentViewController?.view.window,
                    keyWindow: NSApp.keyWindow
                )
                if shouldClose {
                    self.closePopover()
                    return true
                }
                return false
            }
            return shouldConsume ? nil : event
        }
    }

    private func removeDismissMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }
}
