import AppKit
import SwiftUI

struct MenuBarView: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    @AppStorage(AppSettingsKey.iconVariant) private var iconVariantRaw = AppIconVariant.optionA.rawValue
    @State private var query = ""

    private var activeVariant: AppIconVariant {
        AppIconVariant(rawValue: iconVariantRaw) ?? .optionA
    }

    private var matchingEntries: [ShortcutEntry] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return store.allEntries
            .filter { $0.isEnabled && $0.matches(query: q) }
            .prefix(8)
            .map { $0 }
    }

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(activeVariant.appIconImageName)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                Text("Shortcut Manager")
                    .font(.headline)
                Spacer()
                if !store.conflictGroups.isEmpty {
                    Label("\(store.conflictGroups.count)", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .help("\(store.conflictGroups.count) shortcut conflict(s)")
                        .accessibilityLabel("\(store.conflictGroups.count) shortcut \(store.conflictGroups.count == 1 ? "conflict" : "conflicts")")
                }
            }

            TextField("Quick search shortcuts…", text: $query)
                .textFieldStyle(.roundedBorder)

            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                if matchingEntries.isEmpty {
                    Text("No matching shortcuts")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(matchingEntries) { entry in
                            Button {
                                openMainWindow(selecting: entry.id)
                            } label: {
                                HStack {
                                    Text(entry.title)
                                        .lineLimit(1)
                                    Spacer()
                                    if let combo = entry.combo {
                                        Text(combo.displayString)
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Divider()
            }

            if !store.customHotkeys.isEmpty {
                Text("Custom Hotkeys")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)

                ForEach(store.customHotkeys.prefix(6)) { hotkey in
                    HStack {
                        Button {
                            Task { await store.run(hotkey.action) }
                        } label: {
                            Label(hotkey.name, systemImage: hotkey.action.kind.systemImage)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .disabled(!hotkey.isEnabled)

                        Spacer()
                        if let combo = hotkey.combo {
                            Text(combo.displayString)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if store.customHotkeys.count > 6 {
                    Button {
                        ui.sidebar = .custom
                        ui.searchText = ""
                        ui.comboFilter = nil
                        openMainWindow(selecting: nil)
                    } label: {
                        Text("+\(store.customHotkeys.count - 6) more")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Divider()
            }

            if let error = store.lastError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .accessibilityHidden(true)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        store.lastError = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss error")
                }
                Divider()
            } else if let status = store.lastActionMessage {
                let isFailure = status.hasPrefix("✗")
                HStack(spacing: 6) {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(isFailure ? .red : .secondary)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        store.lastActionMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss status message")
                }
                Divider()
            }

            Toggle("Pause Custom Hotkeys", isOn: $store.customHotkeysPaused)
                .toggleStyle(.switch)
                .controlSize(.small)

            Divider()

            HStack {
                Button("Open Shortcut Manager") {
                    openMainWindow(selecting: nil)
                }
                Spacer()
                Button("Settings…") {
                    NSApp.setActivationPolicy(.regular)
                    AppDelegate.applyApplicationIcon(variant: activeVariant)
                    openSettings()
                    NSApp.activate()
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            for window in NSApp.windows where window.isMiniaturized && window.identifier?.rawValue.hasPrefix("main") == false {
                                window.deminiaturize(nil)
                            }
                            NSApp.activate()
                        }
                    }
                }
                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
            }
        }
        .padding(14)
        .frame(width: 310)
        .onAppear {
            AppDelegate.openMainWindowAction = { openWindow(id: "main") }
        }
    }

    private func openMainWindow(selecting id: String?) {
        if let id {
            ui.sidebar = .all
            ui.searchText = ""
            ui.comboFilter = nil
            ui.selectedEntryID = id
        }
        AppDelegate.openMainWindowAction = { openWindow(id: "main") }
        AppDelegate.showMainWindow(using: { openWindow(id: "main") })
    }
}
