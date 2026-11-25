import AppKit
import SwiftUI

struct SettingsView: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    @Environment(\.openWindow) private var openWindow

    @AppStorage(AppSettingsKey.showMenuBarIcon) private var showMenuBarIcon = true
    @AppStorage(AppSettingsKey.hideDockIconWhenClosed) private var hideDockIconWhenClosed = true
    @AppStorage(AppSettingsKey.cheatSheetEnabled) private var cheatSheetEnabled = true
    @AppStorage(AppSettingsKey.cheatSheetHoldDuration) private var cheatSheetHoldDuration = 1.0
    @AppStorage(AppSettingsKey.iconVariant) private var iconVariantRaw = AppIconVariant.optionA.rawValue

    @State private var launchAtLoginStatus = LaunchAtLogin.status
    @State private var launchAtLoginError: String?
    @State private var accessibilityGranted = Permissions.accessibilityGranted
    @State private var confirmRestoreBackup: Backup?
    @State private var presentedProfileSheet: PresentedSheet?
    @State private var settingsWindow: NSWindow?
    @State private var finderError: String?

    private var activeVariant: AppIconVariant {
        AppIconVariant(rawValue: iconVariantRaw) ?? .optionA
    }

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }

            cheatSheetTab
                .tabItem { Label("Cheat Sheet", systemImage: "rectangle.grid.2x2") }

            backupsTab
                .tabItem { Label("Backups", systemImage: "clock.arrow.circlepath") }

            permissionsTab
                .tabItem { Label("Permissions", systemImage: "hand.raised") }

            profilesTab
                .tabItem { Label("Profiles", systemImage: "square.and.arrow.up.on.square") }
        }
        .padding(20)
        .frame(width: 540, height: 420)
        .sheet(item: $presentedProfileSheet) { sheet in
            switch sheet {
            case .exportProfile:
                ExportProfileSheet()
                    .environment(store)
            case .importProfile(let url):
                ImportProfileSheet(fileURL: url)
                    .environment(store)
            case .newCustomHotkey, .newAppMenuShortcut:
                EmptyView()
            }
        }
        .background(SettingsWindowResolver { window in
            if settingsWindow !== window {
                settingsWindow = window
                ui.isSettingsWindowKey = window?.isKeyWindow ?? false
            }
        })
        .onAppear {
            AppDelegate.openMainWindowAction = { openWindow(id: "main") }
            ui.isSettingsWindowKey = settingsWindow?.isKeyWindow ?? false
            refreshSystemStatuses()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSystemStatuses()
        }
        .onDisappear {
            ui.isSettingsWindowKey = false
            ui.isSettingsSheetPresented = false
        }
        .onChange(of: presentedProfileSheet != nil) { _, isPresented in
            ui.isSettingsSheetPresented = isPresented
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let w = note.object as? NSWindow, w === settingsWindow else { return }
            ui.isSettingsWindowKey = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            guard let w = note.object as? NSWindow, w === settingsWindow else { return }
            ui.isSettingsWindowKey = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            guard let w = note.object as? NSWindow, w === settingsWindow else { return }
            ui.isSettingsWindowKey = false
        }
        .alert("Shortcut Manager", isPresented: Binding(
            get: {
                let mainVisible = NSApp.windows.contains {
                    $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible && !$0.isMiniaturized
                }
                return store.lastError != nil && presentedProfileSheet == nil && (ui.isSettingsWindowKey || !mainVisible)
            },
            set: { if !$0 { store.lastError = nil } }
        )) {
            Button("OK", role: .cancel) { store.lastError = nil }
        } message: {
            Text(store.lastError ?? "")
        }
    }

    private func refreshSystemStatuses() {
        launchAtLoginStatus = LaunchAtLogin.status
        accessibilityGranted = Permissions.accessibilityGranted
    }

    // MARK: Tabs

    private var generalTab: some View {
        Form {
            Section("Startup & Menu Bar") {
                Toggle("Launch at login", isOn: Binding(
                    get: { launchAtLoginStatus == .enabled || launchAtLoginStatus == .requiresApproval },
                    set: { newValue in
                        do {
                            try LaunchAtLogin.set(newValue)
                            launchAtLoginError = nil
                            launchAtLoginStatus = LaunchAtLogin.status
                        } catch {
                            launchAtLoginError = error.localizedDescription
                            launchAtLoginStatus = LaunchAtLogin.status
                        }
                    }
                ))
                if launchAtLoginStatus == .requiresApproval {
                    HStack(spacing: 8) {
                        Label("Approval required in System Settings → General → Login Items.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Open Login Items…") {
                            LaunchAtLogin.openLoginItemsSettings()
                        }
                        .font(.caption)
                    }
                }
                if let launchAtLoginError {
                    Text(launchAtLoginError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Toggle("Show icon in menu bar", isOn: $showMenuBarIcon)
                    .onChange(of: showMenuBarIcon) { _, newValue in
                        if !newValue { hideDockIconWhenClosed = false }
                        AppDelegate.updateActivationPolicy()
                    }
                Toggle("Hide Dock icon when main window is closed", isOn: $hideDockIconWhenClosed)
                    .disabled(!showMenuBarIcon)
                    .onChange(of: hideDockIconWhenClosed) { _, _ in
                        AppDelegate.updateActivationPolicy()
                    }
            }

            Section("Icon Appearance") {
                HStack(spacing: 12) {
                    ForEach(AppIconVariant.allCases) { variant in
                        let isSelected = variant == activeVariant
                        Button {
                            iconVariantRaw = variant.rawValue
                            AppDelegate.applyApplicationIcon(variant: variant)
                        } label: {
                            VStack(spacing: 6) {
                                HStack(spacing: 8) {
                                    Image(variant.appIconImageName)
                                        .resizable()
                                        .interpolation(.high)
                                        .frame(width: 44, height: 44)
                                        .accessibilityHidden(true)
                                    Image(variant.menuBarImageName)
                                        .resizable()
                                        .interpolation(.high)
                                        .frame(width: 18, height: 18)
                                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                                        .accessibilityHidden(true)
                                }
                                Text(variant.title)
                                    .font(.caption.weight(isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? .primary : .secondary)
                                Text(variant.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .formStyle(.grouped)
    }

    private var cheatSheetTab: some View {
        Form {
            Section {
                Toggle("Show shortcut cheat sheet when holding ⌘", isOn: $cheatSheetEnabled)
                Slider(value: $cheatSheetHoldDuration, in: 0.4...3.0, step: 0.2) {
                    Text("Hold duration: \(cheatSheetHoldDuration, specifier: "%.1f")s")
                }
                Text("Hold the Command (⌘) key by itself in any application to see an overlay of its menu shortcuts. Requires Accessibility permission for other apps.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Preview") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("See how the floating overlay looks")
                            .font(.callout)
                        Text("Displays Shortcut Manager's menu shortcuts in the centered HUD overlay.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        CheatSheetController.shared.showPreview()
                    } label: {
                        Label("Preview Cheat Sheet", systemImage: "eye")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var backupsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Automatic & Manual Snapshots")
                    .font(.headline)
                Spacer()
                Button("Reveal in Finder") {
                    do {
                        try CustomHotkeyStorage.ensureSecureDirectory(at: store.backupManager.directory)
                        if !NSWorkspace.shared.open(store.backupManager.directory) {
                            finderError = "Couldn't open \(store.backupManager.directory.path) in Finder."
                        }
                    } catch {
                        finderError = "Couldn't open backups folder: \(error.localizedDescription)"
                    }
                }
                Button("Create Snapshot Now") {
                    store.createBackup(reason: "Manual snapshot")
                }
                .buttonStyle(.borderedProminent)
            }

            if store.backups.isEmpty {
                ContentUnavailableView("No Backups Yet",
                                       systemImage: "clock.arrow.circlepath",
                                       description: Text("Shortcut Manager creates an automatic snapshot before making its first change to system settings."))
            } else {
                List(store.backups) { backup in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(backup.reason.isEmpty ? backup.id : backup.reason)
                                .fontWeight(.medium)
                            Text(backup.createdAt.formatted(date: .abbreviated, time: .standard))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Restore…") {
                            confirmRestoreBackup = backup
                        }
                    }
                }
            }
        }
        .confirmationDialog("Restore Backup?",
                            isPresented: Binding(get: { confirmRestoreBackup != nil }, set: { if !$0 { confirmRestoreBackup = nil } }),
                            presenting: confirmRestoreBackup) { backup in
            Button("Restore Settings", role: .destructive) {
                Task { await store.restore(backup) }
                confirmRestoreBackup = nil
            }
            Button("Cancel", role: .cancel) { confirmRestoreBackup = nil }
        } message: { backup in
            Text("This will restore system and app menu shortcuts to the snapshot from \(backup.createdAt.formatted()). A new backup of your current state will be saved first.")
        }
        .alert("Backups Folder", isPresented: Binding(
            get: { finderError != nil },
            set: { if !$0 { finderError = nil } }
        )) {
            Button("OK", role: .cancel) { finderError = nil }
        } message: {
            Text(finderError ?? "")
        }
    }

    private var permissionsTab: some View {
        Form {
            Section("Accessibility") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: accessibilityGranted ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(accessibilityGranted ? .green : .orange)
                            .accessibilityHidden(true)
                        Text(accessibilityGranted ? "Granted" : "Not Granted")
                            .fontWeight(.medium)
                        Spacer()
                        Button {
                            accessibilityGranted = Permissions.accessibilityGranted
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .help("Refresh status")
                        .accessibilityLabel("Refresh Accessibility status")
                    }

                    HStack(spacing: 10) {
                        Button("Request") {
                            accessibilityGranted = Permissions.requestAccessibility()
                        }
                        Button("Open System Settings") {
                            Permissions.openAccessibilitySettings()
                        }
                    }
                }
                .padding(.vertical, 4)

                Text("Accessibility is only needed for inspecting other apps' menu bars and the hold-⌘ cheat sheet. Custom global hotkeys use Carbon and work without any special permission.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { accessibilityGranted = Permissions.accessibilityGranted }
    }

    private var profilesTab: some View {
        Form {
            Section("Portable JSON Profiles") {
                HStack {
                    Button("Export Profile…") {
                        presentedProfileSheet = .exportProfile
                    }
                    Button("Import Profile…") {
                        if let url = ProfileFilePanels.chooseProfileURL() {
                            presentedProfileSheet = .importProfile(url)
                        }
                    }
                }
                Text("Profiles let you share or version-control your system shortcuts, app menu shortcuts, and custom hotkeys as a single JSON file.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct SettingsWindowResolver: NSViewRepresentable {
    let onResolve: (NSWindow?) -> Void

    func makeNSView(context: Context) -> WindowObservingNSView {
        let view = WindowObservingNSView(frame: .zero)
        view.onResolve = onResolve
        return view
    }

    func updateNSView(_ nsView: WindowObservingNSView, context: Context) {
        nsView.onResolve = onResolve
        if nsView.window != nil {
            onResolve(nsView.window)
        }
    }
}

private final class WindowObservingNSView: NSView {
    var onResolve: ((NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onResolve?(window)
    }
}
