import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit
import SwiftUI
import XCTest
@testable import ShortcutManager

@MainActor
final class ScreenshotGeneratorTests: XCTestCase {

    private func pumpRunLoop(seconds: TimeInterval = 0.6) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
    }

    private func forceActiveVisualEffects(in view: NSView?) {
        guard let view else { return }
        if let vfx = view as? NSVisualEffectView {
            vfx.state = .active
        }
        for sub in view.subviews {
            forceActiveVisualEffects(in: sub)
        }
    }

    private func activateSelfInWindowServer() async {
        NSApp.setActivationPolicy(.regular)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = false
        _ = try? await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config)
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate()
    }

    private func captureWindowImage(_ window: NSWindow) async -> NSBitmapImageRep? {
        let winID = CGWindowID(window.windowNumber)
        if let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
           let scWindow = content.windows.first(where: { $0.windowID == winID }) {
            let filter = SCContentFilter(desktopIndependentWindow: scWindow)
            let config = SCStreamConfiguration()
            let scale = max(1.0, window.backingScaleFactor)
            config.width = max(1, Int(scWindow.frame.width * scale))
            config.height = max(1, Int(scWindow.frame.height * scale))
            config.showsCursor = false
            if let cgImage = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                return NSBitmapImageRep(cgImage: cgImage)
            }
        }

        // Fallback when headless or when Screen Recording permission is unavailable
        if let targetView = window.contentView?.superview ?? window.contentView {
            let bounds = targetView.bounds
            if bounds.width > 0, bounds.height > 0,
               let rep = targetView.bitmapImageRepForCachingDisplay(in: bounds) {
                targetView.cacheDisplay(in: bounds, to: rep)
                return rep
            }
        }
        return nil
    }

    private func captureRealWindow(_ window: NSWindow, size: NSSize, to outURL: URL) async throws {
        await activateSelfInWindowServer()
        let previousAppAppearance = NSApp.appearance
        defer { NSApp.appearance = previousAppAppearance }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        window.appearance = NSAppearance(named: .darkAqua)
        window.setContentSize(size)
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()

        pumpRunLoop(seconds: 0.8)
        forceActiveVisualEffects(in: window.contentView?.superview)
        window.displayIfNeeded()
        pumpRunLoop(seconds: 0.3)

        if let rep = await captureWindowImage(window),
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: outURL)
            return
        }
        throw NSError(domain: "ScreenshotGen", code: 10)
    }

    private func captureStandaloneView<V: View>(
        rootView: V,
        size: NSSize,
        title: String = "Shortcut Manager",
        styleMask: NSWindow.StyleMask = [.titled, .closable],
        transparentWindow: Bool = false,
        to outURL: URL
    ) async throws {
        let hosting = NSHostingView(
            rootView: rootView
                .environment(\.colorScheme, .dark)
                .environment(\.controlActiveState, .key)
        )
        hosting.frame = NSRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 160, y: 160), size: size),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.appearance = NSAppearance(named: .darkAqua)
        if transparentWindow {
            window.isOpaque = false
            window.backgroundColor = .clear
        } else {
            window.backgroundColor = NSColor.windowBackgroundColor
        }
        window.contentView = hosting
        defer { window.orderOut(nil) }
        try await captureRealWindow(window, size: size, to: outURL)
    }

    func testExportShowcaseScreenshots() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["EXPORT_SCREENSHOTS"] == "1",
            "Set EXPORT_SCREENSHOTS=1 to export showcase screenshots."
        )

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let outDir = repoRoot.appendingPathComponent("docs/assets/screenshots", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShortcutManager-Screenshots-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = try XCTUnwrap(AppDelegate.store)
        let ui = try XCTUnwrap(AppDelegate.ui)
        await store.reloadAll()

        // Seed Custom Global Hotkeys
        try store.addCustomHotkey(CustomHotkey(
            name: "Quick Launch Terminal",
            combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.command]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
        ))
        try store.addCustomHotkey(CustomHotkey(
            name: "Toggle macOS Dark Mode",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_D), modifiers: [.control, .option, .command]),
            action: HotkeyAction(
                kind: .appleScript,
                value: "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode"
            )
        ))
        try store.addCustomHotkey(CustomHotkey(
            name: "Copy Git Commit SHA",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_G), modifiers: [.control, .option, .command]),
            action: HotkeyAction(
                kind: .shellScript,
                value: "git rev-parse --short HEAD | pbcopy\necho \"Copied HEAD SHA to clipboard\""
            )
        ))
        try store.createBackup(reason: "Automatic snapshot before first change")

        pumpRunLoop(seconds: 0.4)
        let mainWindow = try XCTUnwrap(
            NSApp.windows.first(where: { $0.title == "Shortcut Manager" }) ?? NSApp.windows.first
        )

        // 1. Real Main Window (All Shortcuts + SystemShortcutDetailView for #184)
        ui.sidebar = .all
        ui.selectedEntryID = "system.184"
        try await captureRealWindow(
            mainWindow,
            size: NSSize(width: 1320, height: 680),
            to: outDir.appendingPathComponent("main-window.png")
        )

        // 2. Real Main Window in Conflicts View (Sidebar = .conflicts + Conflicting Custom Hotkey Detail)
        ui.sidebar = .conflicts
        let conflictHK = try XCTUnwrap(store.customHotkeys.first)
        ui.selectedEntryID = "custom.\(conflictHK.id.uuidString)"
        try await captureRealWindow(
            mainWindow,
            size: NSSize(width: 1320, height: 580),
            to: outDir.appendingPathComponent("conflicts-view.png")
        )

        // 3. Menu Bar Popover (MenuBarView)
        try await captureStandaloneView(
            rootView: MenuBarView()
                .environment(store)
                .environment(ui)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor))
                ),
            size: NSSize(width: 310, height: 340),
            styleMask: [.borderless],
            transparentWindow: true,
            to: outDir.appendingPathComponent("menubar-popover.png")
        )

        // 4. Hold-⌘ Cheat Sheet HUD (CheatSheetView)
        let safariIcon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari")
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
        let sampleMenus: [MenuItemInfo] = [
            MenuItemInfo(path: ["File", "New Window"], combo: KeyCombo(keyCode: UInt16(kVK_ANSI_N), modifiers: [.command]), isEnabled: true),
            MenuItemInfo(path: ["File", "New Private Window"], combo: KeyCombo(keyCode: UInt16(kVK_ANSI_N), modifiers: [.command, .shift]), isEnabled: true),
            MenuItemInfo(path: ["File", "Export as PDF…"], combo: KeyCombo(keyCode: UInt16(kVK_ANSI_E), modifiers: [.command, .shift]), isEnabled: true),
            MenuItemInfo(path: ["File", "Close Tab"], combo: KeyCombo(keyCode: UInt16(kVK_ANSI_W), modifiers: [.command]), isEnabled: true),
            MenuItemInfo(path: ["Edit", "Undo"], combo: KeyCombo(keyCode: UInt16(kVK_ANSI_Z), modifiers: [.command]), isEnabled: true),
            MenuItemInfo(path: ["Edit", "Find", "Find…"], combo: KeyCombo(keyCode: UInt16(kVK_ANSI_F), modifiers: [.command]), isEnabled: true),
            MenuItemInfo(path: ["Edit", "AutoFill", "Passwords…"], combo: KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.command, .shift]), isEnabled: true),
            MenuItemInfo(path: ["View", "Show Tab Overview"], combo: KeyCombo(keyCode: UInt16(kVK_ANSI_Backslash), modifiers: [.command, .shift]), isEnabled: true),
            MenuItemInfo(path: ["View", "Show Reader"], combo: KeyCombo(keyCode: UInt16(kVK_ANSI_R), modifiers: [.command, .shift]), isEnabled: true),
            MenuItemInfo(path: ["View", "Show Web Inspector"], combo: KeyCombo(keyCode: UInt16(kVK_ANSI_I), modifiers: [.command, .option]), isEnabled: true),
            MenuItemInfo(path: ["Window", "Tile Window to Left of Screen"], combo: KeyCombo(keyCode: UInt16(kVK_LeftArrow), modifiers: [.control, .option]), isEnabled: true),
            MenuItemInfo(path: ["Window", "Minimize"], combo: KeyCombo(keyCode: UInt16(kVK_ANSI_M), modifiers: [.command]), isEnabled: true)
        ]
        try await captureStandaloneView(
            rootView: CheatSheetView(appName: "Safari", appIcon: safariIcon, items: sampleMenus, onClose: {}),
            size: NSSize(width: 820, height: 360),
            styleMask: [.borderless],
            transparentWindow: true,
            to: outDir.appendingPathComponent("cheatsheet-hud.png")
        )

        // 5. Settings Window
        try await captureStandaloneView(
            rootView: SettingsView().environment(store).environment(ui),
            size: NSSize(width: 540, height: 420),
            title: "Shortcut Manager Settings",
            styleMask: [.titled, .closable],
            to: outDir.appendingPathComponent("settings-icons.png")
        )

        // 6. Import Profile Preview Sheet
        let sampleProfile = ShortcutProfile(
            system: [
                ShortcutProfile.SystemItem(
                    id: 64,
                    name: "Show Spotlight search",
                    enabled: true,
                    combo: KeyCombo(keyCode: UInt16(kVK_Space), modifiers: [.option])
                )
            ],
            appMenus: [
                ShortcutProfile.AppMenuItem(
                    domain: "com.apple.Safari",
                    menuTitle: "\u{1b}File\u{1b}New Private Window",
                    keyEquivalent: "@$p"
                )
            ],
            custom: [
                CustomHotkey(
                    name: "Restart CoreAudio Daemon",
                    combo: KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.control, .option, .command]),
                    action: HotkeyAction(kind: .shellScript, value: "killall coreaudiod")
                )
            ]
        )
        let profileURL = tempDir.appendingPathComponent("workstation-profile.json")
        try ProfileCodec.encode(sampleProfile).write(to: profileURL)

        try await captureStandaloneView(
            rootView: ImportProfileSheet(fileURL: profileURL)
                .environment(store)
                .background(Color(nsColor: .windowBackgroundColor)),
            size: NSSize(width: 760, height: 340),
            styleMask: [.borderless],
            to: outDir.appendingPathComponent("profile-import-diff.png")
        )

        // 7. Custom Global Hotkey Inspector
        let scriptHK = try XCTUnwrap(store.customHotkeys.last)
        store.lastActionFeedback = ActionFeedback(message: "Copied HEAD SHA to clipboard", isError: false, hotkeyID: scriptHK.id)
        try await captureStandaloneView(
            rootView: CustomHotkeyDetailView(hotkeyID: scriptHK.id)
                .environment(store)
                .background(Color(nsColor: .windowBackgroundColor)),
            size: NSSize(width: 480, height: 430),
            styleMask: [.borderless],
            to: outDir.appendingPathComponent("detail-custom-hotkey.png")
        )
    }
}
