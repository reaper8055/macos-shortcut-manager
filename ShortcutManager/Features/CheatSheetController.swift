import AppKit
import SwiftUI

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
    private var panel: NSPanel?
    private(set) var isShowing = false
    private(set) var isPreviewMode = false

    private init() {}

    var isEnabled: Bool {
        UserDefaults.standard.object(forKey: AppSettingsKey.cheatSheetEnabled) as? Bool ?? true
    }

    var holdDuration: Double {
        let d = UserDefaults.standard.double(forKey: AppSettingsKey.cheatSheetHoldDuration)
        return d > 0 ? d : 1.0
    }

    static func normalizedModifierFlags(_ rawFlags: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
        rawFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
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

    func start() {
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
            self?.cancelOrDismiss()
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
    }

    func handleFlagsChanged(_ flags: NSEvent.ModifierFlags) {
        if isPreviewMode { return }
        if AppDelegate.store?.isRecording == true {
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
        let items = Self.readInProcessMenuItems(layout: KeyboardLayout.shared)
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
            items = Self.readInProcessMenuItems(layout: layout)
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

    /// Reads Shortcut Manager's own `NSApp.mainMenu` in-process without needing Accessibility permissions.
    private static func readInProcessMenuItems(layout: KeyboardLayout) -> [MenuItemInfo] {
        var result: [MenuItemInfo] = []
        if let mainMenu = NSApp.mainMenu {
            for top in mainMenu.items.dropFirst() {
                guard let sub = top.submenu else { continue }
                let topTitle = top.title.isEmpty ? sub.title : top.title
                guard !topTitle.isEmpty else { continue }
                collectNSMenu(menu: sub, path: [topTitle], depth: 1, maxDepth: 4, layout: layout, into: &result)
            }
        }
        if !result.isEmpty { return result }

        // Fallback sample items if mainMenu has not populated yet
        return [
            MenuItemInfo(path: ["File", "New Custom Hotkey…"], combo: KeyCombo(keyCode: 45, modifiers: [.command]), isEnabled: true),
            MenuItemInfo(path: ["File", "New App Menu Shortcut…"], combo: KeyCombo(keyCode: 45, modifiers: [.command, .shift]), isEnabled: true),
            MenuItemInfo(path: ["File", "Import Profile…"], combo: KeyCombo(keyCode: 31, modifiers: [.command]), isEnabled: true),
            MenuItemInfo(path: ["File", "Export Profile…"], combo: KeyCombo(keyCode: 14, modifiers: [.command, .shift]), isEnabled: true),
            MenuItemInfo(path: ["View", "Reload Shortcuts"], combo: KeyCombo(keyCode: 15, modifiers: [.command]), isEnabled: true),
        ]
    }

    private static func collectNSMenu(
        menu: NSMenu,
        path: [String],
        depth: Int,
        maxDepth: Int,
        layout: KeyboardLayout,
        into result: inout [MenuItemInfo]
    ) {
        guard depth <= maxDepth else { return }
        for item in menu.items where !item.isSeparatorItem && !item.isHidden {
            let title = item.title
            guard !title.isEmpty else { continue }
            let nextPath = path + [title]
            if let sub = item.submenu {
                collectNSMenu(menu: sub, path: nextPath, depth: depth + 1, maxDepth: maxDepth, layout: layout, into: &result)
            } else if !item.keyEquivalent.isEmpty {
                var mods = Modifiers(eventFlags: item.keyEquivalentModifierMask)
                let key = item.keyEquivalent
                if key != key.lowercased() && key.lowercased() != key.uppercased() {
                    mods.insert(.shift)
                }
                let combo: KeyCombo?
                if let special = SpecialKeys.byUserKeyEquivalent[key] {
                    combo = KeyCombo(keyCode: special.keyCode, modifiers: mods)
                } else if let code = layout.keyCode(for: key.lowercased()) {
                    combo = KeyCombo(keyCode: code, modifiers: mods)
                } else {
                    combo = nil
                }
                if let combo {
                    result.append(MenuItemInfo(path: nextPath, combo: combo, isEnabled: item.isEnabled))
                }
            }
        }
    }

    private func presentPanel(appName: String, appIcon: NSImage?, items: [MenuItemInfo], isPreview: Bool) {
        let content = CheatSheetView(appName: appName, appIcon: appIcon, items: items, isPreview: isPreview) { [weak self] in
            self?.dismiss()
        }
        let hosting = NSHostingView(rootView: content)
        let size = NSSize(width: 820, height: 520)

        let p: NSPanel
        if let existing = panel {
            p = existing
        } else {
            p = NSPanel(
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

        p.contentView = hosting
        let mouseLocation = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        if let screen = targetScreen {
            p.setFrame(Self.centeredPanelFrame(size: size, in: screen.visibleFrame), display: true)
        }
        p.orderFrontRegardless()
        isShowing = true
    }
}

struct CheatSheetView: View {
    let appName: String
    let appIcon: NSImage?
    let items: [MenuItemInfo]
    var isPreview: Bool = false
    let onClose: () -> Void

    private var groupedMenus: [(menu: String, items: [MenuItemInfo])] {
        var order: [String] = []
        var dict: [String: [MenuItemInfo]] = [:]
        for item in items {
            let top = item.topMenu
            if dict[top] == nil { order.append(top) }
            dict[top, default: []].append(item)
        }
        return order.map { ($0, dict[$0] ?? []) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if let appIcon {
                    Image(nsImage: appIcon)
                        .resizable()
                        .frame(width: 28, height: 28)
                        .accessibilityHidden(true)
                }
                Text("\(appName) Shortcuts")
                    .font(.title3.bold())
                if isPreview {
                    Text("Preview")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                }
                Spacer()
                Text(isPreview ? "Press Esc or click × to close" : "Release ⌘ to close")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close cheat sheet")
            }
            .padding(.bottom, 4)

            Divider()

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), alignment: .topLeading)], spacing: 16) {
                    ForEach(groupedMenus, id: \.menu) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.menu)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            ForEach(group.items) { item in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(item.path.dropFirst().joined(separator: " ▸ "))
                                        .font(.callout)
                                        .lineLimit(1)
                                    Spacer(minLength: 8)
                                    if let combo = item.combo {
                                        Text(combo.displayString)
                                            .font(.system(.callout, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .padding(10)
                        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
