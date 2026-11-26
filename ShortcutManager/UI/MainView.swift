import SwiftUI

struct MainView: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    @Environment(\.openWindow) private var openWindow
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var filterCache = FilteredEntriesCache()
    @State private var presentedError: PresentableError?

    private var filteredEntries: [ShortcutEntry] {
        filterCache.entries(for: store, ui: ui)
    }

    var body: some View {
        @Bindable var ui = ui
        let entries = ui.sidebar == .conflicts ? [] : filteredEntries

        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240)
        } content: {
            VStack(spacing: 0) {
                if let backgroundError = store.backgroundError {
                    backgroundErrorBanner(backgroundError)
                }
                if store.needsLogout {
                    logoutBanner
                }

                filterBar(count: ui.sidebar == .conflicts ? filteredEntries.count : entries.count)

                Divider()

                if ui.sidebar == .conflicts {
                    ConflictsListView()
                } else {
                    entriesTableView(entries: entries)
                }
            }
            .navigationSplitViewColumnWidth(min: 440, ideal: 560)
        } detail: {
            detailPane
                .navigationSplitViewColumnWidth(min: 340, ideal: 400)
        }
        .searchable(text: $ui.searchText, prompt: "Search by name, category, or symbols…")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    ui.presentedSheet = .newCustomHotkey
                } label: {
                    Label("New Custom Hotkey", systemImage: "plus")
                }
                .help("Create a custom global hotkey (⌘N)")

                Button {
                    if case .appMenuDomain(let d) = ui.sidebar {
                        ui.presentedSheet = .newAppMenuShortcut(domain: d)
                    } else {
                        ui.presentedSheet = .newAppMenuShortcut(domain: nil)
                    }
                } label: {
                    Label("New App Shortcut", systemImage: "menubar.rectangle")
                }
                .help("Add an app menu shortcut (⇧⌘N)")

                Button {
                    Task { await store.reloadAll() }
                } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
                .help("Reload shortcuts from macOS preferences (⌘R)")
            }
        }
        .sheet(item: $ui.presentedSheet) { sheet in
            switch sheet {
            case .newCustomHotkey:
                NewCustomHotkeySheet()
                    .environment(store)
                    .environment(ui)
            case .newAppMenuShortcut(let domain):
                NewAppMenuShortcutSheet(initialDomain: domain)
                    .environment(store)
            case .exportProfile:
                ExportProfileSheet()
                    .environment(store)
            case .importProfile(let url):
                ImportProfileSheet(fileURL: url)
                    .environment(store)
            }
        }
        .onAppear {
            AppDelegate.registerOpenMainWindowAction { openWindow(id: "main") }
        }
        .errorAlert($presentedError)
    }

    // MARK: Subviews

    private func backgroundErrorBanner(_ error: PresentableError) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(error.message)
                    .font(.caption)
                if let recovery = error.recovery, !recovery.isEmpty {
                    Text(recovery)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Dismiss") { store.backgroundError = nil }
                .font(.caption)
        }
        .padding(8)
        .background(.red.opacity(0.15))
    }

    private var logoutBanner: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text("Some system shortcut changes may require logging out and back in to take effect.")
                .font(.caption)
            Spacer()
            Button("Dismiss") { store.needsLogout = false }
                .font(.caption)
        }
        .padding(8)
        .background(.orange.opacity(0.15))
    }

    private func filterBar(count: Int) -> some View {
        @Bindable var ui = ui
        return HStack(spacing: 12) {
            LabeledContent {
                ShortcutRecorderView(
                    combo: $ui.comboFilter,
                    requireModifier: false,
                    showConflicts: false,
                    accessibilityLabel: "Filter by key"
                )
            } label: {
                Text("Filter by key:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(count) shortcuts")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func entriesTableView(entries: [ShortcutEntry]) -> some View {
        @Bindable var ui = ui
        return Table(entries, selection: $ui.selectedEntryID) {
            TableColumn("Shortcut") { entry in
                HStack(spacing: 6) {
                    if store.conflictingIDs.contains(entry.id) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .help("Conflicts with another active shortcut")
                            .accessibilityLabel("Conflicts with another active shortcut")
                    }
                    if let combo = entry.combo {
                        Text(combo.displayString)
                            .font(.system(.body, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                    } else {
                        Text("—")
                            .foregroundStyle(.tertiary)
                            .accessibilityLabel("No shortcut assigned")
                    }
                }
            }
            .width(min: 115, ideal: 145, max: 190)

            TableColumn("Name") { entry in
                HStack(spacing: 6) {
                    Text(entry.title)
                    if entry.isCustomized, case .system = entry.source {
                        Text("Modified")
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                    }
                }
            }

            TableColumn("Source") { entry in
                Text(entry.source.kindName)
                    .foregroundStyle(.secondary)
            }
            .width(80)

            TableColumn("Category", value: \.category)
                .width(min: 110, ideal: 140, max: 200)

            TableColumn("On") { entry in
                Toggle("", isOn: Binding(
                    get: { entry.isEnabled },
                    set: { newValue in toggleEnabled(entry, to: newValue) }
                ))
                .labelsHidden()
                .accessibilityLabel("Enable \(entry.title)")
                .disabled(isToggleDisabled(for: entry))
            }
            .width(48)
        }
    }

    @ViewBuilder
    private var detailPane: some View {
        if let id = ui.selectedEntryID, let entry = store.entry(id: id) {
            switch entry.source {
            case .system:
                SystemShortcutDetailView(entry: entry)
                    .id(entry.id)
            case .appMenu:
                AppMenuShortcutDetailView(entry: entry)
                    .id(entry.id)
            case .custom(let uuid):
                CustomHotkeyDetailView(hotkeyID: uuid)
                    .id(entry.id)
            }
        } else {
            ContentUnavailableView(
                "Select a Shortcut",
                systemImage: "keyboard",
                description: Text("Choose any shortcut from the list to view or edit its key combination.")
            )
        }
    }

    private func isToggleDisabled(for entry: ShortcutEntry) -> Bool {
        if case .appMenu = entry.source { return true }
        return entry.isReadOnly
    }

    private func toggleEnabled(_ entry: ShortcutEntry, to value: Bool) {
        do {
            switch entry.source {
            case .system(let id):
                try store.setSystemEnabled(id: id, enabled: value)
            case .custom(let uuid):
                if var hotkey = store.customHotkey(id: uuid) {
                    hotkey.isEnabled = value
                    try store.updateCustomHotkey(hotkey)
                }
            case .appMenu:
                break
            }
        } catch {
            presentedError = PresentableError(error)
        }
    }
}

@MainActor
private final class FilteredEntriesCache {
    private struct FilterKey: Equatable {
        let sidebar: SidebarItem
        let searchText: String
        let comboFilter: KeyCombo?
        let systemEntries: [ShortcutEntry]
        let appMenuEntries: [ShortcutEntry]
        let customHotkeys: [CustomHotkey]
        let conflictingIDs: Set<String>
    }

    private var lastKey: FilterKey?
    private var cached: [ShortcutEntry] = []

    func entries(for store: ShortcutStore, ui: UIState) -> [ShortcutEntry] {
        let sidebar = ui.sidebar ?? .all
        let key = FilterKey(
            sidebar: sidebar,
            searchText: ui.searchText,
            comboFilter: ui.comboFilter,
            systemEntries: store.systemEntries,
            appMenuEntries: store.appMenuEntries,
            customHotkeys: store.customHotkeys,
            conflictingIDs: store.conflictingIDs
        )
        if key == lastKey {
            return cached
        }

        let base: [ShortcutEntry]
        switch sidebar {
        case .all:
            base = store.allEntries
        case .conflicts:
            base = store.allEntries.filter { store.conflictingIDs.contains($0.id) }
        case .systemAll:
            base = store.systemEntries
        case .systemCategory(let cat):
            base = store.systemEntries.filter { $0.category == cat }
        case .appMenusAll:
            base = store.appMenuEntries
        case .appMenuDomain(let domain):
            base = store.appMenuEntries.filter {
                if case .appMenu(let d, _) = $0.source { return d == domain }
                return false
            }
        case .custom:
            base = store.customEntries
        }

        let filtered = base.filter { $0.matches(query: ui.searchText, comboFilter: ui.comboFilter) }
        lastKey = key
        cached = filtered
        return filtered
    }
}
