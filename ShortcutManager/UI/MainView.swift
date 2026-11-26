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
        let isConflicts = ui.sidebar == .conflicts
        let entries = isConflicts ? [] : filteredEntries
        let filterCount = isConflicts
            ? store.filteredConflictGroups(query: ui.searchText, comboFilter: ui.comboFilter).count
            : entries.count

        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 280)
        } content: {
            VStack(spacing: 0) {
                if let backgroundError = store.backgroundError {
                    StatusBanner(
                        severity: .error,
                        message: backgroundError.message,
                        recovery: backgroundError.recovery,
                        cornerRadius: 0,
                        actionTitle: "Dismiss"
                    ) {
                        store.backgroundError = nil
                    }
                }
                if store.needsLogout {
                    StatusBanner(
                        severity: .warning,
                        message: "Some system shortcut changes may require logging out and back in to take effect.",
                        cornerRadius: 0,
                        actionTitle: "Dismiss"
                    ) {
                        store.needsLogout = false
                    }
                }

                filterBar(count: filterCount)

                Divider()

                if isConflicts {
                    ConflictsListView()
                } else {
                    entriesTableView(entries: entries)
                }
            }
            .navigationSplitViewColumnWidth(min: 520, ideal: 580)
        } detail: {
            detailPane
                .navigationSplitViewColumnWidth(min: 360, ideal: 400)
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
        .frame(minWidth: 1080, minHeight: 560)
    }

    // MARK: Subviews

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
            .width(min: 105, ideal: 130, max: 170)

            TableColumn("Name") { entry in
                HStack(spacing: 6) {
                    Text(entry.title)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(1)
                    if entry.isCustomized, case .system = entry.source {
                        Text("Modified")
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                            .fixedSize()
                    }
                }
            }
            .width(min: 180, ideal: 230)

            TableColumn("Source") { entry in
                Text(entry.source.kindName)
                    .foregroundStyle(.secondary)
            }
            .width(min: 62, ideal: 72, max: 90)

            TableColumn("Category", value: \.category)
                .width(min: 95, ideal: 120, max: 170)

            TableColumn("On") { entry in
                Toggle("", isOn: Binding(
                    get: { entry.isEnabled },
                    set: { newValue in toggleEnabled(entry, to: newValue) }
                ))
                .labelsHidden()
                .accessibilityLabel("Enable \(entry.title)")
                .disabled(isToggleDisabled(for: entry))
            }
            .width(44)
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

private extension SidebarItem {
    var entryScope: ShortcutStore.EntryScope {
        switch self {
        case .all: .all
        case .conflicts: .conflicts
        case .systemAll: .systemAll
        case .systemCategory(let category): .systemCategory(category)
        case .appMenusAll: .appMenusAll
        case .appMenuDomain(let domain): .appMenuDomain(domain)
        case .custom: .custom
        }
    }
}

@MainActor
private final class FilteredEntriesCache {
    private struct FilterKey: Equatable {
        let sidebar: SidebarItem
        let searchText: String
        let comboFilter: KeyCombo?
        let storeRevision: Int
    }

    private var lastKey: FilterKey?
    private var cached: [ShortcutEntry] = []

    func entries(for store: ShortcutStore, ui: UIState) -> [ShortcutEntry] {
        let sidebar = ui.sidebar ?? .all
        let key = FilterKey(
            sidebar: sidebar,
            searchText: ui.searchText,
            comboFilter: ui.comboFilter,
            storeRevision: store.revision
        )
        if key == lastKey {
            return cached
        }

        let filtered = store.filteredEntries(
            scope: sidebar.entryScope,
            query: ui.searchText,
            comboFilter: ui.comboFilter
        )
        lastKey = key
        cached = filtered
        return filtered
    }
}

#if DEBUG
#Preview("Main View") {
    MainView()
        .environment(PreviewFixtures.makeStore())
        .environment(UIState())
        .frame(width: 1220, height: 740)
}
#endif
