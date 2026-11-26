import AppKit
import SwiftUI

private final class CheatSheetPanel: NSPanel {
    var allowKeyWindow = false

    override var canBecomeKey: Bool {
        allowKeyWindow
    }
}

/// Displays a floating translucent cheat-sheet overlay of the frontmost app's menu shortcuts
/// when the user holds ⌘ alone for a configurable duration.
@MainActor
final class CheatSheetController {
    static let shared = CheatSheetController()

    private var flagsMonitor: Any?
    private var keyDownMonitor: Any?
    private var mouseDownMonitor: Any?
    private var localFlagsMonitor: Any?
    private var localKeyDownMonitor: Any?
    private var localMouseDownMonitor: Any?
    private var panelCloseObserver: NSObjectProtocol?
    private var holdTask: Task<Void, Never>?
    private var axScanTask: Task<[MenuItemInfo], Never>?
    private var holdGeneration: UInt64 = 0
    private var panel: CheatSheetPanel?
    private let userDefaults: UserDefaults
    private var isRecordingProvider: @MainActor () -> Bool = { false }
    private(set) var isShowing = false
    private(set) var isPreviewMode = false

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    var isEnabled: Bool {
        userDefaults.object(forKey: AppSettingsKey.cheatSheetEnabled) as? Bool ?? true
    }

    var holdDuration: Double {
        AppSettingsKey.clampedHoldDuration(from: userDefaults.double(forKey: AppSettingsKey.cheatSheetHoldDuration))
    }

    static func normalizedModifierFlags(_ rawFlags: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
        rawFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
    }

    static func shouldDismissOnLocalMouseDown(screenPoint: NSPoint, panelFrame: NSRect?) -> Bool {
        guard let panelFrame else { return true }
        return !panelFrame.contains(screenPoint)
    }

    static func centeredPanelFrame(size: NSSize, in visibleFrame: NSRect) -> NSRect {
        let clampedSize = NSSize(
            width: min(size.width, visibleFrame.width),
            height: min(size.height, visibleFrame.height)
        )
        let origin = NSPoint(
            x: max(visibleFrame.minX, min(visibleFrame.midX - clampedSize.width / 2, visibleFrame.maxX - clampedSize.width)),
            y: max(visibleFrame.minY, min(visibleFrame.midY - clampedSize.height / 2, visibleFrame.maxY - clampedSize.height))
        )
        return NSRect(origin: origin, size: clampedSize)
    }

    func start(isRecording: @escaping @MainActor () -> Bool = { false }) {
        self.isRecordingProvider = isRecording
        guard flagsMonitor == nil else { return }
        flagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let flags = Self.normalizedModifierFlags(event.modifierFlags)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.handleFlagsChanged(flags) }
            }
        }
        keyDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if self?.isPreviewMode == true && keyCode == 53 {
                        self?.dismiss()
                    } else {
                        self?.cancelOrDismiss()
                    }
                }
            }
        }
        mouseDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.cancelOrDismiss() }
            }
        }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let flags = Self.normalizedModifierFlags(event.modifierFlags)
            self?.handleFlagsChanged(flags)
            return event
        }
        localKeyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if self?.isPreviewMode == true {
                if event.keyCode == 53 { // Escape closes preview
                    self?.dismiss()
                    return nil
                }
                return event
            }
            self?.cancelOrDismiss()
            return event
        }
        localMouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self else { return event }
            if Self.shouldDismissOnLocalMouseDown(screenPoint: NSEvent.mouseLocation, panelFrame: self.panel?.frame) {
                self.cancelOrDismiss()
            }
            return event
        }
    }

    func stop() {
        for monitor in [flagsMonitor, keyDownMonitor, mouseDownMonitor, localFlagsMonitor, localKeyDownMonitor, localMouseDownMonitor] {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
        flagsMonitor = nil
        keyDownMonitor = nil
        mouseDownMonitor = nil
        localFlagsMonitor = nil
        localKeyDownMonitor = nil
        localMouseDownMonitor = nil
        if let panelCloseObserver {
            NotificationCenter.default.removeObserver(panelCloseObserver)
            self.panelCloseObserver = nil
        }
        dismiss()
        panel = nil
        isRecordingProvider = { false }
    }

    func handleFlagsChanged(_ flags: NSEvent.ModifierFlags) {
        if isPreviewMode { return }
        if isRecordingProvider() {
            cancelOrDismiss()
            return
        }
        guard isEnabled else {
            cancelOrDismiss()
            return
        }
        let normalized = Self.normalizedModifierFlags(flags)
        if normalized == .command {
            guard holdTask == nil && !isShowing else { return }
            let duration = holdDuration
            holdGeneration &+= 1
            let generation = holdGeneration
            holdTask = Task { @MainActor [weak self] in
                defer {
                    if self?.holdGeneration == generation {
                        self?.holdTask = nil
                    }
                }
                try? await Task.sleep(for: .seconds(duration))
                guard !Task.isCancelled else { return }
                await self?.showForFrontmostApp()
            }
        } else {
            cancelOrDismiss()
        }
    }

    private func cancelOrDismiss() {
        holdTask?.cancel()
        holdTask = nil
        axScanTask?.cancel()
        axScanTask = nil
        if isShowing && !isPreviewMode {
            dismiss()
        }
    }

    func dismiss() {
        holdTask?.cancel()
        holdTask = nil
        axScanTask?.cancel()
        axScanTask = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        isShowing = false
        isPreviewMode = false
    }

    /// Shows the cheat sheet immediately in preview mode using Shortcut Manager's own menu bar shortcuts.
    func showPreview() {
        holdTask?.cancel()
        holdTask = nil
        axScanTask?.cancel()
        axScanTask = nil
        let items = InProcessMenuReader.readInProcessMenuItems(layout: KeyboardLayout.shared)
        isPreviewMode = true
        presentPanel(
            appName: "Shortcut Manager",
            appIcon: NSApp.applicationIconImage,
            items: items,
            isPreview: true
        )
    }

    func showForFrontmostApp() async {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let pid = app.processIdentifier
        let appName = app.localizedName ?? "Application"
        let appIcon = app.icon
        let layout = KeyboardLayout.shared

        let items: [MenuItemInfo]
        if pid == ProcessInfo.processInfo.processIdentifier {
            items = InProcessMenuReader.readInProcessMenuItems(layout: layout)
        } else {
            guard Permissions.accessibilityGranted else { return }
            axScanTask?.cancel()
            let scanTask = Task.detached(priority: .userInitiated) {
                AccessibilityMenuReader.readMenuItems(pid: pid, layout: layout)
                    .filter { $0.combo != nil }
            }
            axScanTask = scanTask
            items = await withTaskCancellationHandler {
                await scanTask.value
            } onCancel: {
                scanTask.cancel()
            }
            if axScanTask == scanTask {
                axScanTask = nil
            }
        }

        guard !Task.isCancelled, !items.isEmpty else { return }
        isPreviewMode = false
        presentPanel(appName: appName, appIcon: appIcon, items: items, isPreview: false)
    }

    private func presentPanel(appName: String, appIcon: NSImage?, items: [MenuItemInfo], isPreview: Bool) {
        let content = CheatSheetView(appName: appName, appIcon: appIcon, items: items, isPreview: isPreview) { [weak self] in
            self?.dismiss()
        }
        let hosting = NSHostingView(rootView: content)
        let size = NSSize(width: 820, height: 520)

        let p: CheatSheetPanel
        if let existing = panel {
            p = existing
        } else {
            p = CheatSheetPanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.nonactivatingPanel, .hudWindow, .utilityWindow, .titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            p.isFloatingPanel = true
            p.level = .floating
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            p.titleVisibility = .hidden
            p.titlebarAppearsTransparent = true
            p.isMovableByWindowBackground = true
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            panelCloseObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: p,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.axScanTask?.cancel()
                    self?.axScanTask = nil
                    self?.panel?.contentView = nil
                    self?.isShowing = false
                    self?.isPreviewMode = false
                }
            }
            panel = p
        }

        p.allowKeyWindow = isPreview
        p.contentView = hosting
        let mouseLocation = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        if let screen = targetScreen {
            p.setFrame(Self.centeredPanelFrame(size: size, in: screen.visibleFrame), display: true)
        }
        if isPreview {
            p.makeKeyAndOrderFront(nil)
        } else {
            p.orderFrontRegardless()
        }
        isShowing = true
    }
}
