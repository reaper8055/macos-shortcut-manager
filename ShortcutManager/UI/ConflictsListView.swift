import AppKit
import SwiftUI

struct ConflictsListView: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    @Environment(\.undoManager) private var undoManager

    @State private var pendingDeleteEntry: ShortcutEntry?
    @State private var presentedError: PresentableError?

    private var effectiveUndoManager: UndoManager? {
        store.undoManager ?? undoManager
    }

    private var filteredGroups: [ConflictGroup] {
        store.filteredConflictGroups(criteria: ui.filterCriteria)
    }

    private var entrySelection: Binding<String?> {
        Binding(
            get: { ui.selectedEntryID },
            set: { ui.requestSelectEntry($0) }
        )
    }

    /// Accurate macOS dispatch precedence note for mixed-layer conflict groups.
    static func precedenceNote(for group: ConflictGroup) -> String? {
        var hasGlobalHotkey = false
        var hasAppMenu = false
        var hasGlobalAppMenu = false
        var hasPerAppMenu = false

        for entry in group.entries {
            switch entry.source {
            case .system, .custom:
                hasGlobalHotkey = true
            case .appMenu(let domain, _):
                hasAppMenu = true
                if domain == PreferenceDomains.global {
                    hasGlobalAppMenu = true
                } else {
                    hasPerAppMenu = true
                }
            }
        }

        if hasGlobalHotkey && hasAppMenu {
            return "System and Custom Global Hotkeys intercept key presses before App Menu shortcuts receive them."
        }
        if hasGlobalAppMenu && hasPerAppMenu {
            return "The per-app menu shortcut overrides All Applications while that app is frontmost."
        }
        return nil
    }

    var body: some View {
        Group {
            if store.conflictGroups.isEmpty {
                ContentUnavailableView(
                    "No Shortcut Conflicts",
                    systemImage: "checkmark.seal.fill",
                    description: Text("Every enabled shortcut has a unique key combination within its scope.")
                )
            } else if filteredGroups.isEmpty {
                let trimmedQuery = ui.filterCriteria.trimmedQuery
                let isComboOnly = trimmedQuery.isEmpty
                    && ui.comboFilter != nil
                    && ui.sourceFilter == .all
                    && ui.categoryFilter == nil
                    && ui.enabledFilter == .all
                    && !ui.modifiedOnly
                let hasOnlyTextOrCombo = ui.sourceFilter == .all
                    && ui.categoryFilter == nil
                    && ui.enabledFilter == .all
                    && !ui.modifiedOnly
                ContentUnavailableView {
                    if isComboOnly {
                        Label("No Matching Conflicts", systemImage: "keyboard")
                    } else {
                        Label("No Matching Conflicts", systemImage: "magnifyingglass")
                    }
                } description: {
                    if isComboOnly, let combo = ui.comboFilter {
                        Text("No conflicts match the key combination \(combo.displayString).")
                    } else if hasOnlyTextOrCombo && !trimmedQuery.isEmpty {
                        Text("No conflicts match “\(ui.searchText)”\(ui.comboFilter.map { " with \($0.displayString)" } ?? "").")
                    } else {
                        Text("No conflicts match the active search or filters.")
                    }
                } actions: {
                    Button("Clear Filters") {
                        ui.clearAllFilters()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: entrySelection) {
                    ForEach(filteredGroups) { group in
                        Section {
                            ForEach(group.entries) { entry in
                                conflictRow(for: entry)
                                    .accessibilityElement(children: .contain)
                                    .tag(entry.id)
                            }
                        } header: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Label(group.combo.displayString, systemImage: "exclamationmark.triangle.fill")
                                    .font(.system(.headline, design: .monospaced))
                                    .foregroundStyle(.orange)
                                    .fixedSize()
                                    .accessibilityLabel("Conflict on \(group.combo.displayString)")
                                Text(group.scope.map { "in \(InstalledApps.displayName(for: $0))" } ?? "Global conflict")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        } footer: {
                            if let guidance = Self.precedenceNote(for: group) {
                                Label(guidance, systemImage: "info.circle")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.top, 2)
                                    .accessibilityIdentifier("conflicts.precedence.\(group.id)")
                            }
                        }
                    }
                }
            }
        }
        .destructiveConfirmation(
            item: $pendingDeleteEntry,
            title: { _ in "Delete App Menu Shortcut?" },
            message: { "This will remove the custom shortcut for “\($0.title)” in \($0.category)." },
            onConfirm: { deleteAppMenuEntry($0) }
        )
        .errorAlert($presentedError)
    }

    private func conflictRow(for entry: ShortcutEntry) -> some View {
        let regError = hotkeyRegistrationError(for: entry)
        let revealTarget = revealApplicationTarget(for: entry)
        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text("\(entry.source.kindName) • \(store.displayCategory(for: entry))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if let regError {
                    Label(regError, systemImage: "exclamationmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Hotkey registration error: \(regError)")
                        .accessibilityIdentifier("conflicts.error.\(entry.id)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                if let revealTarget {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([revealTarget.url])
                    } label: {
                        Label("Reveal", systemImage: "folder")
                            .labelStyle(.iconOnly)
                    }
                    .help("Reveal \(revealTarget.name) in Finder")
                    .accessibilityLabel("Reveal \(revealTarget.name) in Finder")
                    .accessibilityIdentifier("conflicts.reveal.\(entry.id)")
                }

                if canDisable(entry) {
                    Button("Disable") {
                        disableEntry(entry)
                    }
                    .accessibilityLabel("Disable \(entry.title)")
                    .accessibilityIdentifier("conflicts.disable.\(entry.id)")
                } else if isAppMenu(entry) {
                    Button("Delete…", role: .destructive) {
                        pendingDeleteEntry = entry
                    }
                    .accessibilityLabel("Delete \(entry.title)")
                    .accessibilityIdentifier("conflicts.delete.\(entry.id)")
                }

                Button("Rebind…") {
                    ui.requestSelectEntry(entry.id)
                    ui.isInspectorPresented = true
                }
                .accessibilityLabel("Rebind \(entry.title)")
                .accessibilityIdentifier("conflicts.rebind.\(entry.id)")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.vertical, 2)
    }

    private func revealApplicationTarget(for entry: ShortcutEntry) -> (name: String, url: URL)? {
        guard let url = store.applicationURL(for: entry) else { return nil }
        let name: String
        switch entry.source {
        case .appMenu(let domain, _):
            name = store.installedApps.first(where: { $0.bundleID == domain })?.name
                ?? InstalledApps.displayName(for: domain)
        case .custom(let uuid):
            if let hotkey = store.customHotkey(id: uuid) {
                let bundleID = hotkey.action.value.trimmingCharacters(in: .whitespacesAndNewlines)
                name = store.installedApps.first(where: { $0.bundleID == bundleID })?.name
                    ?? InstalledApps.displayName(for: bundleID)
            } else {
                name = InstalledApps.stripAppSuffix(url.lastPathComponent)
            }
        case .system:
            return nil
        }
        return (name, url)
    }

    private func hotkeyRegistrationError(for entry: ShortcutEntry) -> String? {
        guard case .custom(let uuid) = entry.source else { return nil }
        return store.hotkeyErrors[uuid]
    }

    private func isAppMenu(_ entry: ShortcutEntry) -> Bool {
        if case .appMenu = entry.source { return true }
        return false
    }

    private func canDisable(_ entry: ShortcutEntry) -> Bool {
        guard entry.isEnabled, !entry.isReadOnly else { return false }
        switch entry.source {
        case .system, .custom: return true
        case .appMenu: return false
        }
    }

    private func disableEntry(_ entry: ShortcutEntry) {
        do {
            switch entry.source {
            case .system(let id):
                try store.setSystemEnabled(id: id, enabled: false, undoManager: effectiveUndoManager)
            case .custom(let uuid):
                if var hotkey = store.customHotkey(id: uuid) {
                    hotkey.isEnabled = false
                    try store.updateCustomHotkey(
                        hotkey,
                        undoManager: effectiveUndoManager,
                        actionName: "Disable Hotkey"
                    )
                }
            case .appMenu:
                break
            }
        } catch {
            presentedError = PresentableError(error)
        }
    }

    private func deleteAppMenuEntry(_ entry: ShortcutEntry) {
        guard case .appMenu(let domain, let menuTitle) = entry.source else { return }
        let preservedDirtyFlag = ui.hasUnsavedDetailEdits
        let ownsDraft = ui.selectedEntryID == entry.id
        let targetUndo = effectiveUndoManager
        Task {
            let error = await AppMenuShortcutDetailView.performDelete(
                domain: domain,
                menuTitle: menuTitle,
                store: store,
                ui: ui,
                undoManager: targetUndo
            )
            if !ownsDraft {
                ui.hasUnsavedDetailEdits = preservedDirtyFlag
            }
            presentedError = error
        }
    }
}

#if DEBUG
#Preview("Conflicts List") {
    ConflictsListView()
        .environment(PreviewFixtures.makeStore())
        .environment(UIState())
        .frame(width: 500, height: 400)
}
#endif
