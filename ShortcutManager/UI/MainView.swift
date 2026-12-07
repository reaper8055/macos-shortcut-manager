import AppKit
import SwiftUI

struct MainView: View {
    private struct SelectionReconcileKey: Equatable {
        let sidebar: SidebarItem?
        let filterCriteria: ShortcutFilterCriteria
        let storeRevision: Int
    }

    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.undoManager) private var undoManager
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var filterCache = FilteredEntriesCache()
    @State private var presentedError: PresentableError?
    @State private var pendingEnableReviewHotkey: CustomHotkey?
    @State private var pendingDeleteEntry: ShortcutEntry?
    @State private var sortOrder: [ShortcutSortComparator] = []
    @State private var ownedFilterRecorderSession = RecorderSession()
    var filterRecorderSession: RecorderSession? = nil

    private var activeFilterRecorderSession: RecorderSession {
        filterRecorderSession ?? ownedFilterRecorderSession
    }

    private var effectiveUndoManager: UndoManager? {
        store.undoManager ?? undoManager
    }

    private var filteredEntries: [ShortcutEntry] {
        filterCache.entries(for: store, ui: ui)
    }

    private var inspectorBinding: Binding<Bool> {
        Binding(
            get: { ui.isInspectorPresented },
            set: { ui.requestSetInspectorPresented($0) }
        )
    }

    private var reconcileKey: SelectionReconcileKey {
        SelectionReconcileKey(
            sidebar: ui.sidebar,
            filterCriteria: ui.filterCriteria,
            storeRevision: store.revision
        )
    }

    var body: some View {
        @Bindable var ui = ui
        let sidebar = ui.sidebar ?? .all
        let isConflicts = sidebar == .conflicts
        let conflictGroups = isConflicts
            ? store.filteredConflictGroups(criteria: ui.filterCriteria)
            : []
        let entries = isConflicts ? [] : filteredEntries
        let filterCount = isConflicts ? conflictGroups.count : entries.count
        let totalCount = isConflicts
            ? store.conflictGroups.count
            : store.baseEntriesCount(for: sidebar.entryScope)

        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 280)
        } detail: {
            VStack(spacing: 0) {
                TopBannerSlot()

                OmniboxFilterBar(
                    count: filterCount,
                    totalCount: totalCount,
                    isConflicts: isConflicts,
                    recorderSession: activeFilterRecorderSession
                )

                Divider()

                if isConflicts {
                    ConflictsListView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    entriesTableView(entries: entries, showsSourceColumn: sidebar == .all)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if store.customHotkeysPaused {
                    Divider()
                    PausedHotkeysStatusBar {
                        store.customHotkeysPaused = false
                    }
                }
            }
            .frame(minWidth: 520, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .navigationSplitViewColumnWidth(min: 520, ideal: 580)
            .inspector(isPresented: inspectorBinding) {
                detailPane
                    .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .inspectorColumnWidth(min: 340, ideal: 380, max: 460)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    ui.presentNewCustomHotkey()
                } label: {
                    Label("New Custom Hotkey", systemImage: "plus")
                }
                .help("Create a custom global hotkey (⌘N)")

                Button {
                    ui.presentNewAppMenuShortcut()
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

                Button {
                    ui.requestSetInspectorPresented(!ui.isInspectorPresented)
                } label: {
                    Label(
                        ui.isInspectorPresented ? "Hide Inspector" : "Show Inspector",
                        systemImage: "sidebar.right"
                    )
                }
                .help(ui.isInspectorPresented ? "Hide Inspector (⌥⌘I)" : "Show Inspector (⌥⌘I)")
                .accessibilityIdentifier("toolbar.inspector")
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
                    .environment(ui)
            case .profile(let profileSheet):
                ProfileSheetContent(sheet: profileSheet)
                    .environment(store)
            }
        }
        .onAppear {
            if let undoManager {
                store.undoManager = undoManager
            }
            AppDelegate.registerOpenMainWindowAction { openWindow(id: SceneID.main) }
            AppDelegate.registerOpenSettingsWindowAction { openSettings() }
            reconcileSelectionWithVisibleEntries()
        }
        .onChange(of: undoManager) { _, newUndoManager in
            if let newUndoManager {
                store.undoManager = newUndoManager
            }
        }
        .onChange(of: reconcileKey) { _, _ in
            reconcileSelectionWithVisibleEntries()
        }
        .onChange(of: ui.sidebar) { _, newSidebar in
            // The Source column only exists in All Shortcuts; never keep sorting by a hidden column.
            if (newSidebar ?? .all) != .all {
                sortOrder.removeAll { $0.field == .source }
            }
        }
        .confirmationDialog(
            "Discard Unsaved Changes?",
            isPresented: Binding(
                get: { ui.pendingNavigation != nil },
                set: { if !$0 { ui.cancelPendingNavigation() } }
            ),
            titleVisibility: .visible
        ) {
            Button("Discard", role: .destructive) {
                ui.confirmDiscardPendingNavigation()
            }
            Button("Keep Editing", role: .cancel) {
                ui.cancelPendingNavigation()
            }
        } message: {
            Text("You have unsaved edits in the current shortcut. Do you want to discard them?")
        }
        .errorAlert($presentedError)
        .confirmationDialog(
            "Enable Imported Action?",
            isPresented: Binding(
                get: { pendingEnableReviewHotkey != nil },
                set: { if !$0 { pendingEnableReviewHotkey = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingEnableReviewHotkey
        ) { hotkey in
            Button("Enable Hotkey") {
                pendingEnableReviewHotkey = nil
                do {
                    var updated = hotkey
                    updated.isEnabled = true
                    try store.updateCustomHotkey(
                        updated,
                        undoManager: effectiveUndoManager,
                        actionName: "Enable Hotkey"
                    )
                    store.markImportedHotkeyReviewed(hotkey.id)
                } catch {
                    presentedError = PresentableError(error)
                }
            }
            Button("Inspect First") {
                pendingEnableReviewHotkey = nil
                ui.requestNavigate(
                    sidebar: .custom,
                    selecting: ShortcutEntry.id(forCustom: hotkey.id),
                    clearFilters: true
                )
            }
            Button("Cancel", role: .cancel) {
                pendingEnableReviewHotkey = nil
            }
        } message: { hotkey in
            Text("“\(hotkey.name)” was imported disabled by Script Guard (\(hotkey.action.kind.label)).\n\n\(hotkey.action.summary)\n\nEnable this hotkey now?")
        }
        .destructiveConfirmation(
            item: $pendingDeleteEntry,
            title: { deleteTitle(for: $0) },
            message: { deleteMessage(for: $0) },
            onConfirm: { performDelete($0) }
        )
        .frame(minWidth: ui.isInspectorPresented ? 1060 : 740, minHeight: 560)
    }

    // MARK: Selection

    /// Drops (or protects, when it has unsaved edits) the selected entry if the current sidebar
    /// scope / filters no longer show it.
    private func reconcileSelectionWithVisibleEntries() {
        let visibleIDs: Set<String>
        if ui.sidebar == .conflicts {
            visibleIDs = Set(
                store.filteredConflictGroups(criteria: ui.filterCriteria)
                    .flatMap(\.entries)
                    .map(\.id)
            )
        } else {
            visibleIDs = Set(filteredEntries.map(\.id))
        }
        ui.reconcileSelection(
            visibleEntryIDs: visibleIDs,
            existingEntryIDs: Set(store.allEntries.map(\.id))
        )
    }

    // MARK: Subviews

    static func filterCountLabel(count: Int, isConflicts: Bool) -> String {
        let noun = isConflicts
            ? (count == 1 ? "conflict" : "conflicts")
            : (count == 1 ? "shortcut" : "shortcuts")
        return "\(count) \(noun)"
    }

    @ViewBuilder
    private func entriesTableView(entries: [ShortcutEntry], showsSourceColumn: Bool) -> some View {
        if entries.isEmpty {
            emptyEntriesView
        } else {
            let selectionBinding = Binding<String?>(
                get: { ui.selectedEntryID },
                set: { ui.requestSelectEntry($0) }
            )
            let sortedEntries = ShortcutTableSorting.sorted(
                entries,
                using: effectiveSortOrder(showsSourceColumn: showsSourceColumn),
                categoryName: { store.displayCategory(for: $0) }
            )
            if showsSourceColumn {
                decorated(
                    Table(sortedEntries, selection: selectionBinding, sortOrder: $sortOrder) {
                        shortcutColumn
                        nameColumn
                        sourceColumn
                        categoryColumn
                        enabledColumn
                    }
                )
            } else {
                decorated(
                    Table(sortedEntries, selection: selectionBinding, sortOrder: $sortOrder) {
                        shortcutColumn
                        nameColumn
                        categoryColumn
                        enabledColumn
                    }
                )
            }
        }
    }

    /// Sort order with the Source comparator dropped while that column is hidden.
    private func effectiveSortOrder(showsSourceColumn: Bool) -> [ShortcutSortComparator] {
        showsSourceColumn ? sortOrder : sortOrder.filter { $0.field != .source }
    }

    private func decorated<T: View>(_ table: T) -> some View {
        table
            .contextMenu(forSelectionType: ShortcutEntry.ID.self) { ids in
                rowContextMenu(for: ids)
            } primaryAction: { ids in
                if let id = ids.first {
                    ui.requestSelectEntry(id)
                    ui.isInspectorPresented = true
                }
            }
            .onDeleteCommand {
                requestDeleteSelectedEntry()
            }
    }

    // MARK: Columns

    private var shortcutColumn: some TableColumnContent<ShortcutEntry, ShortcutSortComparator> {
        TableColumn("Shortcut", sortUsing: ShortcutSortComparator(.shortcut)) { entry in
            let regError = hotkeyRegistrationError(for: entry)
            let hasConflict = store.conflictingIDs.contains(entry.id)
            let isDimmed = isDisabledCustomRow(entry)
            HStack(spacing: 6) {
                if let regError {
                    let tooltip = hasConflict
                        ? "\(regError) Also conflicts with another active shortcut."
                        : regError
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.red)
                        .help(tooltip)
                        .accessibilityLabel("Hotkey registration error: \(tooltip)")
                } else if hasConflict {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .help("Conflicts with another active shortcut")
                        .accessibilityLabel("Conflicts with another active shortcut")
                }
                if let combo = entry.combo {
                    Text(combo.displayString)
                        .font(.system(.body, design: .monospaced))
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: RoundedRectangle(token: DesignTokens.Radius.micro))
                } else {
                    Text("—")
                        .foregroundStyle(.tertiary)
                        .accessibilityLabel("No shortcut assigned")
                }
            }
            .opacity(isDimmed ? DesignTokens.Opacity.dimmedRow : 1)
            .accessibilityElement(children: .combine)
        }
        .width(min: 120, ideal: 150, max: 185)
    }

    private var nameColumn: some TableColumnContent<ShortcutEntry, ShortcutSortComparator> {
        TableColumn("Name", sortUsing: ShortcutSortComparator(.name)) { entry in
            let isDimmed = isDisabledCustomRow(entry)
            let isUnreviewed = isUnreviewedImported(entry)
            HStack(spacing: 6) {
                Text(entry.title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
                    .opacity(isDimmed ? DesignTokens.Opacity.dimmedRow : 1)
                if entry.isCustomized, case .system = entry.source {
                    StatusPill(kind: .modified)
                } else if isUnreviewed {
                    StatusPill(kind: .review)
                } else if isDimmed {
                    StatusPill(kind: .disabled)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .width(min: 180, ideal: 230)
    }

    private var sourceColumn: some TableColumnContent<ShortcutEntry, ShortcutSortComparator> {
        TableColumn("Source", sortUsing: ShortcutSortComparator(.source)) { entry in
            Text(entry.source.kindName)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .width(min: 62, ideal: 72, max: 90)
    }

    private var categoryColumn: some TableColumnContent<ShortcutEntry, ShortcutSortComparator> {
        TableColumn("Category", sortUsing: ShortcutSortComparator(.category)) { entry in
            Text(categoryDisplay(for: entry))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .width(min: 95, ideal: 120, max: 170)
    }

    private var enabledColumn: some TableColumnContent<ShortcutEntry, ShortcutSortComparator> {
        TableColumn("On", sortUsing: ShortcutSortComparator(.enabled)) { entry in
            let isAppMenu = isAppMenuEntry(entry)
            Toggle("", isOn: Binding(
                get: { entry.isEnabled },
                set: { newValue in toggleEnabled(entry, to: newValue) }
            ))
            .labelsHidden()
            .accessibilityLabel("Enable \(entry.title)")
            .disabled(isToggleDisabled(for: entry))
            .appMenuAlwaysEnabledNote(isAppMenu)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .width(44)
    }

    // MARK: Row actions

    @ViewBuilder
    private func rowContextMenu(for ids: Set<ShortcutEntry.ID>) -> some View {
        if ids.count == 1, let id = ids.first, let entry = store.entry(id: id) {
            if let combo = entry.combo {
                Button("Copy Shortcut") {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(combo.displayString, forType: .string)
                }
            }
            if !isToggleDisabled(for: entry) {
                Button(entry.isEnabled ? "Disable" : "Enable") {
                    toggleEnabled(entry, to: !entry.isEnabled)
                }
            }
            if case .system(let systemID) = entry.source, entry.isCustomized, !entry.isReadOnly {
                Button("Reset to macOS Default") {
                    do {
                        try store.resetSystemShortcut(id: systemID, undoManager: effectiveUndoManager)
                    } catch {
                        presentedError = PresentableError(error)
                    }
                }
            }
            if let appURL = store.applicationURL(for: entry) {
                Button("Reveal Application in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([appURL])
                }
            }
            if isDeletable(entry) {
                Divider()
                Button("Delete…", role: .destructive) {
                    pendingDeleteEntry = entry
                }
            }
        }
    }

    private func isDeletable(_ entry: ShortcutEntry) -> Bool {
        switch entry.source {
        case .custom, .appMenu: true
        case .system: false
        }
    }

    /// ⌫ on the table: asks to delete the selected app-menu / custom entry.
    private func requestDeleteSelectedEntry() {
        guard !store.isRecording,
              ui.presentedSheet == nil,
              pendingDeleteEntry == nil,
              let id = ui.selectedEntryID,
              let entry = store.entry(id: id),
              isDeletable(entry) else { return }
        pendingDeleteEntry = entry
    }

    private func deleteTitle(for entry: ShortcutEntry) -> String {
        if case .custom = entry.source { return "Delete Custom Hotkey?" }
        return "Delete App Menu Shortcut?"
    }

    private func deleteMessage(for entry: ShortcutEntry) -> String {
        if case .custom = entry.source {
            return "Are you sure you want to delete “\(entry.title)”?"
        }
        return "This will remove the custom shortcut for “\(entry.title)” in \(entry.category)."
    }

    private func performDelete(_ entry: ShortcutEntry) {
        // The detail helpers clear the unsaved-edits flag; only the selected entry owns that draft.
        let preservedDirtyFlag = ui.hasUnsavedDetailEdits
        let ownsDraft = ui.selectedEntryID == entry.id
        let targetUndo = effectiveUndoManager
        switch entry.source {
        case .custom(let uuid):
            presentedError = CustomHotkeyDetailView.performDelete(
                id: uuid,
                store: store,
                ui: ui,
                undoManager: targetUndo
            )
            if !ownsDraft { ui.hasUnsavedDetailEdits = preservedDirtyFlag }
        case .appMenu(let domain, let menuTitle):
            Task {
                let error = await AppMenuShortcutDetailView.performDelete(
                    domain: domain,
                    menuTitle: menuTitle,
                    store: store,
                    ui: ui,
                    undoManager: targetUndo
                )
                if !ownsDraft { ui.hasUnsavedDetailEdits = preservedDirtyFlag }
                presentedError = error
            }
        case .system:
            break
        }
    }

    @ViewBuilder
    private var emptyEntriesView: some View {
        if ui.hasActiveFilters {
            ContentUnavailableView {
                Label("No Matching Shortcuts", systemImage: "magnifyingglass")
            } description: {
                Text("No shortcuts match the active search or filters.")
            } actions: {
                Button("Clear Filters") {
                    ui.clearAllFilters()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let copy = emptyScopeCopy
            ContentUnavailableView(
                copy.title,
                systemImage: copy.systemImage,
                description: Text(copy.description)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var emptyScopeCopy: (title: String, systemImage: String, description: String) {
        switch ui.sidebar ?? .all {
        case .custom:
            (
                "No Custom Hotkeys",
                "bolt.fill",
                "Click + in the toolbar or press ⌘N to create a custom global hotkey."
            )
        case .appMenusAll, .appMenuDomain:
            (
                "No App Menu Shortcuts",
                "menubar.rectangle",
                "Add an app menu shortcut to assign or override keyboard shortcuts for menu items."
            )
        case .systemAll, .systemCategory:
            (
                "No System Shortcuts",
                "apple.logo",
                "No system shortcuts were found in this category."
            )
        case .all, .conflicts:
            (
                "No Shortcuts",
                "keyboard",
                "No shortcuts are configured yet."
            )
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
                if let hotkey = store.customHotkey(id: uuid) {
                    CustomHotkeyDetailView(hotkey: hotkey)
                        .id(entry.id)
                }
            }
        } else {
            ContentUnavailableView(
                "Select a Shortcut",
                systemImage: "keyboard",
                description: Text("Choose any shortcut from the list to view or edit its key combination.")
            )
        }
    }

    private func hotkeyRegistrationError(for entry: ShortcutEntry) -> String? {
        guard case .custom(let uuid) = entry.source else { return nil }
        return store.hotkeyErrors[uuid]
    }

    private func isAppMenuEntry(_ entry: ShortcutEntry) -> Bool {
        if case .appMenu = entry.source { return true }
        return false
    }

    private func isDisabledCustomRow(_ entry: ShortcutEntry) -> Bool {
        if case .custom = entry.source { return !entry.isEnabled }
        return false
    }

    private func isUnreviewedImported(_ entry: ShortcutEntry) -> Bool {
        if case .custom(let uuid) = entry.source {
            return store.unreviewedImportedHotkeyIDs.contains(uuid)
        }
        return false
    }

    private func categoryDisplay(for entry: ShortcutEntry) -> String {
        store.displayCategory(for: entry)
    }

    private func isToggleDisabled(for entry: ShortcutEntry) -> Bool {
        isAppMenuEntry(entry) || entry.isReadOnly
    }

    private func toggleEnabled(_ entry: ShortcutEntry, to value: Bool) {
        do {
            switch entry.source {
            case .system(let id):
                try store.setSystemEnabled(id: id, enabled: value, undoManager: effectiveUndoManager)
            case .custom(let uuid):
                if value,
                   store.unreviewedImportedHotkeyIDs.contains(uuid),
                   let hotkey = store.customHotkey(id: uuid) {
                    pendingEnableReviewHotkey = hotkey
                    return
                }
                if var hotkey = store.customHotkey(id: uuid) {
                    hotkey.isEnabled = value
                    try store.updateCustomHotkey(
                        hotkey,
                        undoManager: effectiveUndoManager,
                        actionName: value ? "Enable Hotkey" : "Disable Hotkey"
                    )
                }
            case .appMenu:
                break
            }
        } catch {
            presentedError = PresentableError(error)
        }
    }
}

private extension View {
    /// Explains why App Menu rows cannot be toggled; other rows get no help / hint at all.
    @ViewBuilder
    func appMenuAlwaysEnabledNote(_ isAppMenu: Bool) -> some View {
        if isAppMenu {
            self
                .accessibilityHint("App menu shortcuts are always enabled while defined")
                .help("App menu shortcuts are always enabled while defined")
        } else {
            self
        }
    }
}

@MainActor
private final class FilteredEntriesCache {
    private struct FilterKey: Equatable {
        let sidebar: SidebarItem
        let criteria: ShortcutFilterCriteria
        let storeRevision: Int
    }

    private var lastKey: FilterKey?
    private var cached: [ShortcutEntry] = []

    func entries(for store: ShortcutStore, ui: UIState) -> [ShortcutEntry] {
        let sidebar = ui.sidebar ?? .all
        let criteria = ui.filterCriteria
        let key = FilterKey(
            sidebar: sidebar,
            criteria: criteria,
            storeRevision: store.revision
        )
        if key == lastKey {
            return cached
        }

        let filtered = store.filteredEntries(
            scope: sidebar.entryScope,
            criteria: criteria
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
