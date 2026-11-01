import AppKit
import SwiftUI

struct SettingsView: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui

    @AppStorage(AppSettingsKey.showMenuBarIcon) private var showMenuBarIcon = true
    @AppStorage(AppSettingsKey.hideDockIconWhenClosed) private var hideDockIconWhenClosed = true
    @AppStorage(AppSettingsKey.cheatSheetEnabled) private var cheatSheetEnabled = true
    @AppStorage(AppSettingsKey.cheatSheetHoldDuration) private var cheatSheetHoldDuration = 1.0

    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchAtLoginError: String?
    @State private var accessibilityGranted = Permissions.accessibilityGranted
    @State private var confirmRestoreBackup: Backup?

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
        .frame(width: 540, height: 380)
    }

    // MARK: Tabs

    private var generalTab: some View {
        Form {
            Toggle("Launch at login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, newValue in
                    do {
                        try LaunchAtLogin.set(newValue)
                        launchAtLoginError = nil
                    } catch {
                        launchAtLoginError = error.localizedDescription
                        launchAtLogin = LaunchAtLogin.isEnabled
                    }
                }
            if let launchAtLoginError {
                Text(launchAtLoginError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Toggle("Show icon in menu bar", isOn: $showMenuBarIcon)
            Toggle("Hide Dock icon when main window is closed", isOn: $hideDockIconWhenClosed)
                .onChange(of: hideDockIconWhenClosed) { _, _ in
                    AppDelegate.updateActivationPolicy()
                }
        }
        .formStyle(.grouped)
    }

    private var cheatSheetTab: some View {
        Form {
            Toggle("Show shortcut cheat sheet when holding ⌘", isOn: $cheatSheetEnabled)
            Slider(value: $cheatSheetHoldDuration, in: 0.4...3.0, step: 0.2) {
                Text("Hold duration: \(cheatSheetHoldDuration, specifier: "%.1f")s")
            }
            Text("Hold the Command (⌘) key by itself in any application to see an overlay of its menu shortcuts. Requires Accessibility permission.")
                .font(.caption)
                .foregroundStyle(.secondary)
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
                    try? FileManager.default.createDirectory(at: BackupManager.defaultDirectory, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(BackupManager.defaultDirectory)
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
    }

    private var permissionsTab: some View {
        Form {
            LabeledContent("Accessibility") {
                HStack {
                    Image(systemName: accessibilityGranted ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(accessibilityGranted ? .green : .orange)
                    Text(accessibilityGranted ? "Granted" : "Not Granted")
                    Spacer()
                    Button("Request") {
                        accessibilityGranted = Permissions.requestAccessibility()
                    }
                    Button("Open System Settings") {
                        Permissions.openAccessibilitySettings()
                    }
                    Button {
                        accessibilityGranted = Permissions.accessibilityGranted
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("Refresh status")
                }
            }

            Text("Accessibility is only needed for inspecting other apps' menu bars and the hold-⌘ cheat sheet. Custom global hotkeys use Carbon and work without any special permission.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .onAppear { accessibilityGranted = Permissions.accessibilityGranted }
    }

    private var profilesTab: some View {
        Form {
            Section("Portable JSON Profiles") {
                HStack {
                    Button("Export Profile…") {
                        ui.presentedSheet = .exportProfile
                    }
                    Button("Import Profile…") {
                        ProfileFilePanels.importProfile(ui: ui)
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
