import AppKit
import SwiftUI

/// Displays a floating translucent cheat-sheet overlay of the frontmost app's menu shortcuts
/// when the user holds ⌘ alone for a configurable duration.
@MainActor
final class CheatSheetController {
    static let shared = CheatSheetController()

    private var flagsMonitor: Any?
    private var keyDownMonitor: Any?
    private var holdTask: Task<Void, Never>?
    private var panel: NSPanel?
    private var isShowing = false

    private init() {}

    var isEnabled: Bool {
        UserDefaults.standard.object(forKey: AppSettingsKey.cheatSheetEnabled) as? Bool ?? true
    }

    var holdDuration: Double {
        let d = UserDefaults.standard.double(forKey: AppSettingsKey.cheatSheetHoldDuration)
        return d > 0 ? d : 1.0
    }

    func start() {
        guard flagsMonitor == nil else { return }
        flagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            Task { @MainActor in self?.handleFlagsChanged(flags) }
        }
        keyDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] _ in
            Task { @MainActor in self?.cancelOrDismiss() }
        }
    }

    private func handleFlagsChanged(_ flags: NSEvent.ModifierFlags) {
        guard isEnabled else {
            cancelOrDismiss()
            return
        }
        if flags == .command {
            guard holdTask == nil && !isShowing else { return }
            let duration = holdDuration
            holdTask = Task { @MainActor [weak self] in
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
        if isShowing {
            panel?.orderOut(nil)
            isShowing = false
        }
    }

    func showForFrontmostApp() async {
        guard Permissions.accessibilityGranted,
              let app = NSWorkspace.shared.frontmostApplication else { return }
        let pid = app.processIdentifier
        let appName = app.localizedName ?? "Application"
        let appIcon = app.icon
        let layout = KeyboardLayout.shared

        let items = await Task.detached(priority: .userInitiated) {
            AccessibilityMenuReader.readMenuItems(pid: pid, layout: layout)
                .filter { $0.combo != nil }
        }.value

        guard !Task.isCancelled, !items.isEmpty else { return }
        presentPanel(appName: appName, appIcon: appIcon, items: items)
    }

    private func presentPanel(appName: String, appIcon: NSImage?, items: [MenuItemInfo]) {
        let content = CheatSheetView(appName: appName, appIcon: appIcon, items: items) { [weak self] in
            self?.cancelOrDismiss()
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
            p.titleVisibility = .hidden
            p.titlebarAppearsTransparent = true
            p.isMovableByWindowBackground = true
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            panel = p
        }

        p.contentView = hosting
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            let origin = NSPoint(
                x: frame.midX - size.width / 2,
                y: frame.midY - size.height / 2
            )
            p.setFrame(NSRect(origin: origin, size: size), display: true)
        }
        p.orderFrontRegardless()
        isShowing = true
    }
}

private struct CheatSheetView: View {
    let appName: String
    let appIcon: NSImage?
    let items: [MenuItemInfo]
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
                }
                Text("\(appName) Shortcuts")
                    .font(.title3.bold())
                Spacer()
                Text("Release ⌘ to close")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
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
