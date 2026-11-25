import SwiftUI

struct MainView: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    @Environment(\.openWindow) private var openWindow
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    private var filteredEntries: [ShortcutEntry] {
        let base: [ShortcutEntry]
        switch ui.sidebar ?? .all {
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

        return base.filter { $0.matches(query: ui.searchText, comboFilter: ui.comboFilter) }
    }

    var body: some View {
        @Bindable var ui = ui
        @Bindable var store = store

        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240)
        } content: {
            VStack(spacing: 0) {
                if store.needsLogout {
                    logoutBanner
                }

                filterBar

                Divider()

                if ui.sidebar == .conflicts {
                    ConflictsListView()
                } else {
                    entriesTableView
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
            AppDelegate.openMainWindowAction = { openWindow(id: "main") }
        }
        .alert("Shortcut Manager", isPresented: Binding(
            get: {
                store.lastError != nil
                    && ui.presentedSheet == nil
                    && !ui.isSettingsSheetPresented
                    && !ui.isSettingsWindowKey
            },
            set: { if !$0 { store.lastError = nil } }
        )) {
            Button("OK", role: .cancel) { store.lastError = nil }
        } message: {
            Text(store.lastError ?? "")
        }
    }

    // MARK: Subviews

    private var logoutBanner: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("Some system shortcut changes may require logging out and back in to take effect.")
                .font(.caption)
            Spacer()
            Button("Dismiss") { store.needsLogout = false }
                .font(.caption)
        }
        .padding(8)
        .background(.orange.opacity(0.15))
    }

    private var filterBar: some View {
        @Bindable var ui = ui
        return HStack(spacing: 12) {
            Text("Filter by key:")
                .font(.caption)
                .foregroundStyle(.secondary)
            ShortcutRecorderView(combo: $ui.comboFilter, requireModifier: false, showConflicts: false)
            Spacer()
            Text("\(filteredEntries.count) shortcuts")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var entriesTableView: some View {
        @Bindable var ui = ui
        return Table(filteredEntries, selection: $ui.selectedEntryID) {
            TableColumn("Shortcut") { entry in
                HStack(spacing: 6) {
                    if store.conflictingIDs.contains(entry.id) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .help("Conflicts with another active shortcut")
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
        switch entry.source {
        case .system(let id):
            store.setSystemEnabled(id: id, enabled: value)
        case .custom(let uuid):
            if var hotkey = store.customHotkey(id: uuid) {
                hotkey.isEnabled = value
                store.updateCustomHotkey(hotkey)
            }
        case .appMenu:
            break
        }
    }
}
