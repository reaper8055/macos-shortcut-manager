import AppKit
import SwiftUI

struct MenuBarView: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    @Environment(AppCoordinator.self) private var coordinator: AppCoordinator?

    @AppStorage(AppSettingsKey.iconVariant) private var iconVariantRaw = AppIconVariant.optionA.rawValue
    @State private var query = ""
    var onDismiss: (@MainActor () -> Void)? = nil

    private var activeVariant: AppIconVariant {
        AppIconVariant(rawValue: iconVariantRaw) ?? .optionA
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespaces)
    }

    private var matchingEntries: [ShortcutEntry] {
        guard !trimmedQuery.isEmpty else { return [] }
        return Array(store.filteredEntries(
            scope: .all,
            criteria: ShortcutFilterCriteria(query: trimmedQuery, enabledFilter: .enabled)
        ).prefix(8))
    }

    private var enabledCustomHotkeys: [CustomHotkey] {
        store.customHotkeys.filter(\.isEnabled)
    }

    private var disabledCustomHotkeys: [CustomHotkey] {
        store.customHotkeys.filter { !$0.isEnabled }
    }

    private var orderedCustomHotkeys: [CustomHotkey] {
        enabledCustomHotkeys + disabledCustomHotkeys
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
                        ui.requestNavigate(sidebar: .conflicts, selecting: nil, clearFilters: true)
                        openMainWindow(selecting: nil)
                    } label: {
                        Label("\(store.conflictGroups.count)", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .padding(2)
                            .contentShape(Rectangle())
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
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .accessibilityHidden(true)
                    Text(error.message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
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
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: feedback.isError ? "xmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(feedback.isError ? .red : .secondary)
                        .accessibilityHidden(true)
                    Text(feedback.message)
                        .font(.caption)
                        .foregroundStyle(feedback.isError ? .red : .secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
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
                    onDismiss?()
                    if let coordinator {
                        coordinator.showSettingsWindow()
                    } else {
                        AppDelegate.showSettingsWindow()
                    }
                }
                .fixedSize()
                Button("Quit") {
                    onDismiss?()
                    NSApplication.shared.terminate(nil)
                }
                .fixedSize()
            }
        }
        .padding(14)
        .frame(width: 360)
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
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(entry.title)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    Spacer(minLength: 4)
                                    if let combo = entry.combo {
                                        Text(combo.displayString)
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .fixedSize()
                                    }
                                }
                                .contentShape(Rectangle())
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

                ForEach(orderedCustomHotkeys.prefix(6)) { hotkey in
                    let regError = store.hotkeyErrors[hotkey.id]
                    Button {
                        Task { await store.run(hotkey.action, hotkeyID: hotkey.id) }
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Label(hotkey.name, systemImage: hotkey.action.kind.systemImage)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if let regError {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.red)
                                    .help(regError)
                                    .accessibilityLabel("Hotkey registration error: \(regError)")
                            }
                            if let combo = hotkey.combo {
                                Text(combo.displayString)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!hotkey.isEnabled)
                    .accessibilityHint(regError.map { "Registration error: \($0). Runs custom hotkey action." } ?? "Runs custom hotkey action")
                }

                if store.customHotkeys.count > 6 {
                    Button {
                        ui.requestNavigate(sidebar: .custom, selecting: nil, clearFilters: true)
                        openMainWindow(selecting: nil)
                    } label: {
                        Text("+\(store.customHotkeys.count - 6) more")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show all \(store.customHotkeys.count) custom hotkeys in main window")
                }

                if !disabledCustomHotkeys.isEmpty {
                    let disabledCount = disabledCustomHotkeys.count
                    let reviewTitle = disabledCount == 1
                        ? "1 disabled hotkey — Review…"
                        : "\(disabledCount) disabled hotkeys — Review…"
                    let targetID = disabledCustomHotkeys.first {
                        store.unreviewedImportedHotkeyIDs.contains($0.id)
                    }?.id ?? disabledCustomHotkeys.first?.id
                    Button {
                        ui.requestNavigate(
                            sidebar: .custom,
                            selecting: targetID.map { ShortcutEntry.id(forCustom: $0) },
                            clearFilters: true
                        )
                        openMainWindow(selecting: nil)
                    } label: {
                        Label(reviewTitle, systemImage: "exclamationmark.shield")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(reviewTitle)
                }
            }
        }
    }

    private func openMainWindow(selecting id: String?) {
        onDismiss?()
        if let id {
            ui.requestNavigate(sidebar: .all, selecting: id, clearFilters: true)
        }
        if let coordinator {
            coordinator.showMainWindow()
        } else {
            AppDelegate.showMainWindow()
        }
    }
}

#if DEBUG
#Preview("Menu Bar") {
    MenuBarView()
        .environment(PreviewFixtures.makeStore())
        .environment(UIState())
}
#endif
