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
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var filterCache = FilteredEntriesCache()
    @State private var presentedError: PresentableError?
    @State private var pendingEnableReviewHotkey: CustomHotkey?
    @State private var ownedFilterRecorderSession = RecorderSession()
    var filterRecorderSession: RecorderSession? = nil

    private var activeFilterRecorderSession: RecorderSession {
        filterRecorderSession ?? ownedFilterRecorderSession
    }

    private var filteredEntries: [ShortcutEntry] {
        filterCache.entries(for: store, ui: ui)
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
        let baseCount = isConflicts
            ? store.conflictGroups.count
            : store.baseEntriesCount(for: sidebar.entryScope)
        let visibleEntryIDs = Set((isConflicts ? conflictGroups.flatMap(\.entries) : entries).map(\.id))
        let existingEntryIDs = Set(store.allEntries.map(\.id))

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
                    Divider()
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
                    Divider()
                }
                if store.customHotkeysPaused {
                    StatusBanner(
                        severity: .warning,
                        message: "Custom hotkeys are paused and will not trigger globally.",
                        cornerRadius: 0,
                        actionTitle: "Resume"
                    ) {
                        store.customHotkeysPaused = false
                    }
                    Divider()
                }
                if let summary = store.lastImportSummary {
                    let pendingReviewIDs = store.pendingImportedReviewIDs
                    if !pendingReviewIDs.isEmpty, let firstID = pendingReviewIDs.first {
                        let count = pendingReviewIDs.count
                        let appliedWord = summary.appliedCount == 1 ? "shortcut" : "shortcuts"
                        let actionWord = count == 1 ? "action" : "actions"
                        StatusBanner(
                            severity: .warning,
                            message: "Imported \(summary.appliedCount) \(appliedWord) — \(count) guarded \(actionWord) imported disabled for review.",
                            systemImage: "exclamationmark.shield.fill",
                            cornerRadius: 0,
                            actionTitle: "Review Disabled (\(count))"
                        ) {
                            ui.requestNavigate(
                                sidebar: .custom,
                                selecting: ShortcutEntry.id(forCustom: firstID),
                                clearFilters: true
                            )
                        }
                        Divider()
                    }
                }
                if !store.lastImportWarnings.isEmpty {
                    StatusBanner(
                        severity: .warning,
                        message: importWarningsSummary(store.lastImportWarnings),
                        recovery: store.lastImportWarnings.count > 1 ? store.lastImportWarnings.joined(separator: " ") : nil,
                        cornerRadius: 0,
                        actionTitle: "Dismiss"
                    ) {
                        store.lastImportWarnings = []
                    }
                    Divider()
                }

                filterBar(count: filterCount, baseCount: baseCount, isConflicts: isConflicts)

                Divider()

                if isConflicts {
                    ConflictsListView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    entriesTableView(entries: entries)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 520, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .navigationSplitViewColumnWidth(min: 520, ideal: 580)
        } detail: {
            detailPane
                .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                .navigationSplitViewColumnWidth(min: 360, ideal: 400)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    guard ui.presentedSheet == nil else { return }
                    ui.presentedSheet = .newCustomHotkey
                } label: {
                    Label("New Custom Hotkey", systemImage: "plus")
                }
                .help("Create a custom global hotkey (⌘N)")

                Button {
                    guard ui.presentedSheet == nil else { return }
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
                    .environment(ui)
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
            AppDelegate.registerOpenSettingsWindowAction { openSettings() }
            ui.reconcileSelection(visibleEntryIDs: visibleEntryIDs, existingEntryIDs: existingEntryIDs)
        }
        .onChange(of: reconcileKey) { _, _ in
            let currentIsConflicts = ui.sidebar == .conflicts
            let currentVisibleIDs: Set<String>
            if currentIsConflicts {
                currentVisibleIDs = Set(
                    store.filteredConflictGroups(criteria: ui.filterCriteria)
                        .flatMap(\.entries)
                        .map(\.id)
                )
            } else {
                currentVisibleIDs = Set(filteredEntries.map(\.id))
            }
            ui.reconcileSelection(
                visibleEntryIDs: currentVisibleIDs,
                existingEntryIDs: Set(store.allEntries.map(\.id))
            )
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
                    try store.updateCustomHotkey(updated)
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
        .frame(minWidth: 1080, minHeight: 560)
    }

    // MARK: Subviews

    private func importWarningsSummary(_ warnings: [String]) -> String {
        if warnings.count == 1, let first = warnings.first {
            return first
        }
        return "\(warnings.count) shortcuts were skipped during profile import."
    }

    static func filterCountLabel(count: Int, isConflicts: Bool) -> String {
        let noun = isConflicts
            ? (count == 1 ? "conflict" : "conflicts")
            : (count == 1 ? "shortcut" : "shortcuts")
        return "\(count) \(noun)"
    }

    private func filterBar(count: Int, baseCount: Int, isConflicts: Bool) -> some View {
        @Bindable var ui = ui
        let sidebar = ui.sidebar ?? .all
        let showSourcePill = sidebar == .all || sidebar == .conflicts
        let categories = store.availableFilterCategories(for: sidebar.entryScope, sourceFilter: ui.sourceFilter)
        let showCategoryPill = categories.count > 1 || ui.categoryFilter != nil
        let showStatePill = !isConflicts
        let isSystemCategory: Bool = if case .systemCategory = sidebar { true } else { false }
        let showModifiedPill = sidebar == .all || sidebar == .conflicts || sidebar == .systemAll || isSystemCategory

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                InlineSearchField(text: $ui.searchText, focusNonce: ui.searchFocusNonce)
                    .frame(minWidth: 185, idealWidth: 230, maxWidth: 270)

                ShortcutRecorderView(
                    combo: $ui.comboFilter,
                    requireModifier: false,
                    showConflicts: false,
                    showReservedHint: false,
                    showInlineFeedback: false,
                    clearButtonPlacement: .trailing,
                    minButtonWidth: 152,
                    session: activeFilterRecorderSession,
                    accessibilityLabel: "Filter by key"
                )

                Spacer(minLength: 4)

                if ui.hasActiveFilters {
                    Button("Clear") {
                        ui.clearAllFilters()
                    }
                    .controlSize(.small)
                    .fixedSize()
                    .help("Clear all active filters")
                    .accessibilityHint("Resets search text, key filter, and all facet filters")
                }

                HStack(spacing: 4) {
                    Text(Self.filterCountLabel(count: count, isConflicts: isConflicts))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .fixedSize()
                    if ui.hasActiveFilters && count != baseCount {
                        ViewThatFits(in: .horizontal) {
                            Text("of \(baseCount)")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .monospacedDigit()
                                .fixedSize()
                            EmptyView()
                        }
                    }
                }
            }

            HStack(spacing: 6) {
                if showSourcePill {
                    let sourceLabel = ui.sourceFilter == .all ? "Source" : "Source: \(ui.sourceFilter.chipLabel)"
                    Menu {
                        ForEach(ShortcutSourceFilter.allCases) { option in
                            Toggle(option.displayLabel, isOn: Binding(
                                get: { ui.sourceFilter == option },
                                set: { isSelected in
                                    let nextSource = isSelected ? option : .all
                                    ui.sourceFilter = nextSource
                                    if let activeCategory = ui.categoryFilter {
                                        let compatible = store.availableFilterCategories(
                                            for: sidebar.entryScope,
                                            sourceFilter: nextSource
                                        )
                                        if !compatible.contains(where: { $0.name == activeCategory }) {
                                            ui.categoryFilter = nil
                                        }
                                    }
                                }
                            ))
                        }
                    } label: {
                        filterPillLabel(
                            title: sourceLabel,
                            trailingChevron: true,
                            isActive: ui.sourceFilter != .all,
                            maxTextWidth: 100
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(maxWidth: 130)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                    .accessibilityIdentifier("filter.source")
                    .help("Filter by shortcut source")
                }

                if showCategoryPill {
                    let defaultCategoryTitle = (sidebar == .custom || ui.sourceFilter == .custom) ? "Action" : "Category"
                    let categoryLabel = ui.categoryFilter ?? defaultCategoryTitle
                    Menu {
                        Toggle("All", isOn: Binding(
                            get: { ui.categoryFilter == nil },
                            set: { if $0 { ui.categoryFilter = nil } }
                        ))
                        if !categories.isEmpty {
                            Divider()
                            ForEach(categories, id: \.name) { item in
                                Toggle("\(item.name) (\(item.count))", isOn: Binding(
                                    get: { ui.categoryFilter == item.name },
                                    set: { ui.categoryFilter = $0 ? item.name : nil }
                                ))
                            }
                        }
                    } label: {
                        filterPillLabel(
                            title: categoryLabel,
                            trailingChevron: true,
                            isActive: ui.categoryFilter != nil,
                            maxTextWidth: 104
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(maxWidth: 136)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                    .accessibilityIdentifier("filter.category")
                    .help("Filter by category or action type")
                }

                if showStatePill {
                    Menu {
                        ForEach(ShortcutEnabledFilter.allCases) { option in
                            Toggle(option.displayLabel, isOn: Binding(
                                get: { ui.enabledFilter == option },
                                set: { ui.enabledFilter = $0 ? option : .all }
                            ))
                        }
                    } label: {
                        filterPillLabel(
                            title: ui.enabledFilter.chipLabel,
                            trailingChevron: true,
                            isActive: ui.enabledFilter != .all
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityIdentifier("filter.state")
                    .help("Filter by enabled state")
                }

                if showModifiedPill {
                    Button {
                        ui.modifiedOnly.toggle()
                    } label: {
                        filterPillLabel(
                            title: "Modified",
                            systemImage: ui.modifiedOnly ? "checkmark.circle.fill" : "slider.horizontal.3",
                            isActive: ui.modifiedOnly
                        )
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .accessibilityIdentifier("filter.modified")
                    .accessibilityValue(ui.modifiedOnly ? "On" : "Off")
                    .accessibilityAddTraits(ui.modifiedOnly ? .isSelected : [])
                    .help("Show only modified or custom shortcuts")
                }

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func filterPillLabel(
        title: String,
        systemImage: String? = nil,
        trailingChevron: Bool = false,
        isActive: Bool,
        maxTextWidth: CGFloat? = nil
    ) -> some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.caption2)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.caption.weight(isActive ? .semibold : .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: maxTextWidth)
            if trailingChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(isActive ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(isActive ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            isActive ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.08),
            in: Capsule()
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    isActive ? Color.accentColor.opacity(0.45) : Color.secondary.opacity(0.24),
                    lineWidth: 1
                )
        )
    }

    @ViewBuilder
    private func entriesTableView(entries: [ShortcutEntry]) -> some View {
        if entries.isEmpty {
            emptyEntriesView
        } else {
            let selectionBinding = Binding<String?>(
                get: { ui.selectedEntryID },
                set: { ui.requestSelectEntry($0) }
            )
            Table(entries, selection: selectionBinding) {
            TableColumn("Shortcut") { entry in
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
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                    } else {
                        Text("—")
                            .foregroundStyle(.tertiary)
                            .accessibilityLabel("No shortcut assigned")
                    }
                }
                .opacity(isDimmed ? 0.65 : 1)
                .accessibilityElement(children: .combine)
            }
            .width(min: 120, ideal: 150, max: 185)

            TableColumn("Name") { entry in
                let isDimmed = isDisabledCustomRow(entry)
                let isUnreviewed = isUnreviewedImported(entry)
                HStack(spacing: 6) {
                    Text(entry.title)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(1)
                        .opacity(isDimmed ? 0.65 : 1)
                    if entry.isCustomized, case .system = entry.source {
                        Text("Modified")
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                            .fixedSize()
                            .accessibilityLabel("Modified from default")
                    } else if isUnreviewed {
                        Text("Review")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.15), in: Capsule())
                            .fixedSize()
                            .accessibilityLabel("Imported disabled for review")
                    } else if isDimmed {
                        Text("Disabled")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.15), in: Capsule())
                            .fixedSize()
                            .accessibilityLabel("Disabled")
                    }
                }
                .accessibilityElement(children: .combine)
            }
            .width(min: 180, ideal: 230)

            TableColumn("Source") { entry in
                Text(entry.source.kindName)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .opacity(isDisabledCustomRow(entry) ? 0.65 : 1)
            }
            .width(min: 62, ideal: 72, max: 90)

            TableColumn("Category") { entry in
                Text(categoryDisplay(for: entry))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .opacity(isDisabledCustomRow(entry) ? 0.65 : 1)
            }
            .width(min: 95, ideal: 120, max: 170)

            TableColumn("On") { entry in
                let isAppMenu = isAppMenuEntry(entry)
                Toggle("", isOn: Binding(
                    get: { entry.isEnabled },
                    set: { newValue in toggleEnabled(entry, to: newValue) }
                ))
                .labelsHidden()
                .accessibilityLabel("Enable \(entry.title)")
                .accessibilityHint(isAppMenu ? "App menu shortcuts are always enabled while defined" : "")
                .disabled(isToggleDisabled(for: entry))
                .help(isAppMenu ? "App menu shortcuts are always enabled while defined" : "")
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .width(44)
        }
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
                try store.setSystemEnabled(id: id, enabled: value)
            case .custom(let uuid):
                if value,
                   store.unreviewedImportedHotkeyIDs.contains(uuid),
                   let hotkey = store.customHotkey(id: uuid) {
                    pendingEnableReviewHotkey = hotkey
                    return
                }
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
