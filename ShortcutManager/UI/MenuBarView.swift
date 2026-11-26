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

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespaces)
    }

    private var matchingEntries: [ShortcutEntry] {
        guard !trimmedQuery.isEmpty else { return [] }
        return Array(store.filteredEntries(scope: .all, query: trimmedQuery, enabledOnly: true).prefix(8))
    }

    private var hasScrollableMiddle: Bool {
        !trimmedQuery.isEmpty || !store.customHotkeys.isEmpty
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
                    Button {
                        ui.sidebar = .conflicts
                        ui.searchText = ""
                        ui.comboFilter = nil
                        ui.selectedEntryID = nil
                        ui.hasUnsavedDetailEdits = false
                        openMainWindow(selecting: nil)
                    } label: {
                        Label("\(store.conflictGroups.count)", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                    .help("\(store.conflictGroups.count) shortcut conflict(s)")
                    .accessibilityLabel("\(store.conflictGroups.count) shortcut \(store.conflictGroups.count == 1 ? "conflict" : "conflicts")")
                }
            }

            TextField("Quick search shortcuts…", text: $query)
                .textFieldStyle(.roundedBorder)

            if hasScrollableMiddle {
                ViewThatFits(in: .vertical) {
                    middleSections
                    ScrollView {
                        middleSections
                    }
                }
                .frame(maxHeight: 340)

                Divider()
            }

            if let error = store.backgroundError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .accessibilityHidden(true)
                    Text(error.message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                        .accessibilityLabel("Error: \(error.message)")
                    Spacer()
                    Button {
                        store.backgroundError = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss error")
                }
                Divider()
            }
            if let feedback = store.lastActionFeedback {
                HStack(spacing: 6) {
                    Image(systemName: feedback.isError ? "xmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(feedback.isError ? .red : .secondary)
                        .accessibilityHidden(true)
                    Text(feedback.message)
                        .font(.caption)
                        .foregroundStyle(feedback.isError ? .red : .secondary)
                        .lineLimit(2)
                        .accessibilityLabel(feedback.isError ? "Error: \(feedback.message)" : feedback.message)
                    Spacer()
                    Button {
                        store.lastActionFeedback = nil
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
                .fixedSize()
                Spacer()
                Button("Settings…") {
                    AppDelegate.showSettingsWindow(using: { openSettings() })
                }
                .fixedSize()
                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .fixedSize()
            }
        }
        .padding(14)
        .frame(width: 360)
        .onAppear {
            AppDelegate.registerOpenMainWindowAction { openWindow(id: "main") }
        }
    }

    @ViewBuilder
    private var middleSections: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !trimmedQuery.isEmpty {
                if matchingEntries.isEmpty {
                    Text("No matching shortcuts")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(matchingEntries) { entry in
                            Button {
                                query = ""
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
                if !store.customHotkeys.isEmpty {
                    Divider()
                }
            }

            if !store.customHotkeys.isEmpty {
                Text("Custom Hotkeys")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)

                ForEach(store.customHotkeys.prefix(6)) { hotkey in
                    Button {
                        Task { await store.run(hotkey.action, hotkeyID: hotkey.id) }
                    } label: {
                        HStack {
                            Label(hotkey.name, systemImage: hotkey.action.kind.systemImage)
                                .lineLimit(1)
                            Spacer()
                            if let combo = hotkey.combo {
                                Text(combo.displayString)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!hotkey.isEnabled)
                    .accessibilityHint("Runs custom hotkey action")
                }

                if store.customHotkeys.count > 6 {
                    Button {
                        ui.sidebar = .custom
                        ui.searchText = ""
                        ui.comboFilter = nil
                        ui.selectedEntryID = nil
                        ui.hasUnsavedDetailEdits = false
                        openMainWindow(selecting: nil)
                    } label: {
                        Text("+\(store.customHotkeys.count - 6) more")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show all \(store.customHotkeys.count) custom hotkeys in main window")
                }
            }
        }
    }

    private func openMainWindow(selecting id: String?) {
        if let id {
            ui.sidebar = .all
            ui.searchText = ""
            ui.comboFilter = nil
            if ui.selectedEntryID != id {
                ui.hasUnsavedDetailEdits = false
            }
            ui.selectedEntryID = id
        }
        AppDelegate.registerOpenMainWindowAction { openWindow(id: "main") }
        AppDelegate.showMainWindow(using: { openWindow(id: "main") })
    }
}

#if DEBUG
#Preview("Menu Bar") {
    MenuBarView()
        .environment(PreviewFixtures.makeStore())
        .environment(UIState())
}
#endif
