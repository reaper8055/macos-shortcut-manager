import AppKit
import SwiftUI

extension SidebarItem {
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

    var showsSourceFilter: Bool {
        self == .all || self == .conflicts
    }

    var showsStateFilter: Bool {
        self != .conflicts
    }

    var showsModifiedFilter: Bool {
        if case .systemCategory = self { return true }
        return self == .all || self == .conflicts || self == .systemAll
    }

    var showsCategoryFilter: Bool {
        switch self {
        case .systemCategory, .appMenuDomain:
            false
        case .all, .conflicts, .systemAll, .appMenusAll, .custom:
            true
        }
    }
}

/// Subtle Finder-style bottom status bar shown below the shortcut list when custom global hotkeys are paused.
struct PausedHotkeysStatusBar: View {
    let onResume: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: "pause.circle.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.orange.opacity(0.8))
                .accessibilityHidden(true)

            Text("Custom global hotkeys are paused")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            Button("Resume", action: onResume)
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .contentShape(Rectangle())
                .fixedSize()
                .accessibilityIdentifier("statusbar.pausedResume")
                .accessibilityLabel("Resume custom global hotkeys")
                .help("Resume custom global hotkeys")
        }
        .padding(.horizontal, 12)
        .frame(height: 26)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.025))
    }
}

/// Single-row omnibox housing search, status/clear controls, key capture, and the multi-facet filter popover.
struct OmniboxFilterBar: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui

    let count: Int
    let totalCount: Int
    let isConflicts: Bool
    let recorderSession: RecorderSession

    @State private var isSearchFocused = false
    @State private var isFilterPopoverPresented: Bool

    init(
        count: Int,
        totalCount: Int,
        isConflicts: Bool,
        recorderSession: RecorderSession,
        initialPopoverPresented: Bool = false
    ) {
        self.count = count
        self.totalCount = totalCount
        self.isConflicts = isConflicts
        self.recorderSession = recorderSession
        _isFilterPopoverPresented = State(initialValue: initialPopoverPresented)
    }

    private var activeSidebar: SidebarItem {
        ui.sidebar ?? .all
    }

    private func facetCount(for sidebar: SidebarItem) -> Int {
        var total = 0
        if sidebar.showsSourceFilter && ui.sourceFilter != .all { total += 1 }
        if ui.categoryFilter != nil { total += 1 }
        if sidebar.showsStateFilter && ui.enabledFilter != .all { total += 1 }
        if sidebar.showsModifiedFilter && ui.modifiedOnly { total += 1 }
        return total
    }

    var body: some View {
        @Bindable var ui = ui
        let sidebar = activeSidebar
        let activeFacets = facetCount(for: sidebar)
        let isFocusedOrRecording = isSearchFocused || recorderSession.isRecording
        let showClearButton = ui.hasActiveFilters && !isFilterPopoverPresented

        HStack(alignment: .center, spacing: 6) {
            HStack(alignment: .center, spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSearchFocused ? Color.accentColor : .secondary)
                    .frame(width: 15)
                    .accessibilityHidden(true)

                InlineSearchField(
                    text: $ui.searchText,
                    placeholder: "Search name, category, or key symbol… (⌘F)",
                    focusNonce: ui.searchFocusNonce,
                    minFieldWidth: 180,
                    onFocusChange: { isSearchFocused = $0 }
                )
                .frame(minWidth: 180, maxWidth: .infinity)
            }

            HStack(alignment: .center, spacing: 4) {
                if showClearButton {
                    OmniboxClearPillButton {
                        recorderSession.stop(store: store)
                        recorderSession.clearValidation()
                        ui.clearAllFilters()
                    }
                }

                omniboxMatchCountLabel(hasActiveFilters: ui.hasActiveFilters)
            }

            Rectangle()
                .fill(Color.primary.opacity(0.14))
                .frame(width: 1, height: 16)
                .accessibilityHidden(true)

            HStack(alignment: .center, spacing: 4) {
                OmniboxKeyFilterButton(
                    combo: $ui.comboFilter,
                    session: recorderSession
                )

                filterMenuButton(activeFacetCount: activeFacets)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 5)
        .frame(height: 34)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isFocusedOrRecording ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.14),
                    lineWidth: isFocusedOrRecording ? 1.5 : 1
                )
        )
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .onChange(of: ui.searchFocusNonce) { _, _ in
            isFilterPopoverPresented = false
        }
        .onChange(of: ui.sidebar) { _, _ in
            isFilterPopoverPresented = false
        }
    }

    @ViewBuilder
    private func omniboxMatchCountLabel(hasActiveFilters: Bool) -> some View {
        let axLabel = MainView.filterCountLabel(count: count, isConflicts: isConflicts)
        if hasActiveFilters {
            (Text("\(count)")
                .fontWeight(.semibold)
                .foregroundStyle(count == 0 ? Color.orange : Color.primary)
                + Text(" of \(totalCount)")
                .foregroundStyle(.secondary))
                .font(.caption.monospacedDigit())
                .fixedSize()
                .accessibilityIdentifier("filter.count")
                .accessibilityLabel(axLabel)
        } else {
            Text(axLabel)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
                .fixedSize()
                .accessibilityIdentifier("filter.count")
                .accessibilityLabel(axLabel)
        }
    }

    private func filterMenuButton(activeFacetCount: Int) -> some View {
        let isActive = activeFacetCount > 0 || isFilterPopoverPresented
        let title = activeFacetCount > 0 ? "Filter (\(activeFacetCount))" : "+ Filter"
        return Button {
            recorderSession.stop(store: store)
            isFilterPopoverPresented.toggle()
        } label: {
            HStack(spacing: 3) {
                Text(title)
                    .font(.caption.weight(isActive ? .semibold : .medium).monospacedDigit())
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(isActive ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(isActive ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
            .padding(.horizontal, 6)
            .frame(width: 74, height: 24)
            .background(
                isActive ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isActive ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.14),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityIdentifier("filter.menu")
        .accessibilityLabel(activeFacetCount > 0 ? "Filters, \(activeFacetCount) active" : "Add filter")
        .help("Filter by source, category, state, or modified")
        .popover(isPresented: $isFilterPopoverPresented, arrowEdge: .bottom) {
            OmniboxFilterPopover(
                isPresented: $isFilterPopoverPresented,
                count: count,
                totalCount: totalCount,
                isConflicts: isConflicts,
                recorderSession: recorderSession
            )
            .environment(store)
            .environment(ui)
        }
    }
}

/// Adaptive WCAG-AA cautionary Amber/Gold `[ × Clear ]` micro-pill (`height: 20pt`, width `< 68pt`).
private struct OmniboxClearPillButton: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false
    let action: () -> Void

    private var foregroundColor: Color {
        if colorScheme == .dark {
            // #FFD60A (Apple systemYellow, ~10.8:1 contrast on dark controlBackgroundColor)
            return Color(red: 1.0, green: 214.0 / 255.0, blue: 10.0 / 255.0)
        } else {
            // #B45309 (WCAG-AA darkened amber/ochre, ~5.0:1 contrast on light controlBackgroundColor)
            return Color(red: 180.0 / 255.0, green: 83.0 / 255.0, blue: 9.0 / 255.0)
        }
    }

    private var fillColor: Color {
        if colorScheme == .dark {
            return Color(red: 1.0, green: 214.0 / 255.0, blue: 10.0 / 255.0)
                .opacity(isHovered ? 0.24 : 0.14)
        } else {
            return Color(red: 245.0 / 255.0, green: 158.0 / 255.0, blue: 11.0 / 255.0)
                .opacity(isHovered ? 0.22 : 0.14)
        }
    }

    private var strokeColor: Color {
        if colorScheme == .dark {
            return Color(red: 1.0, green: 214.0 / 255.0, blue: 10.0 / 255.0)
                .opacity(isHovered ? 0.55 : 0.38)
        } else {
            return Color(red: 217.0 / 255.0, green: 119.0 / 255.0, blue: 6.0 / 255.0)
                .opacity(isHovered ? 0.55 : 0.36)
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .accessibilityHidden(true)
                Text("Clear")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(fillColor, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(strokeColor, lineWidth: 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { isHovered = $0 }
        .onDisappear { isHovered = false }
        .accessibilityIdentifier("filter.clear")
        .accessibilityLabel("Clear")
        .help("Clear all active filters")
    }
}

/// Fixed-width key-capture button inside `OmniboxFilterBar` (`72x24`) guaranteeing zero shift during recording.
private struct OmniboxKeyFilterButton: View {
    @Environment(ShortcutStore.self) private var store
    @Binding var combo: KeyCombo?
    let session: RecorderSession

    private var interpreter: KeyEventInterpreter {
        KeyEventInterpreter(requireModifier: false, allowFunctionModifier: true)
    }

    private var buttonTitle: String {
        if session.isRecording { return "Key…" }
        return combo?.displayString ?? "Key"
    }

    private var isHighlighted: Bool {
        session.isRecording || combo != nil
    }

    var body: some View {
        Button {
            session.toggle(store: store, interpreter: interpreter) { updated in
                combo = updated
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: session.isRecording ? "record.circle.fill" : "keyboard")
                    .font(.caption)
                    .foregroundStyle(
                        session.isRecording
                            ? AnyShapeStyle(.red)
                            : (combo != nil ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                    )
                    .accessibilityHidden(true)
                Text(buttonTitle)
                    .font(.system(.caption, design: combo != nil && !session.isRecording ? .monospaced : .default).weight(isHighlighted ? .semibold : .medium))
                    .foregroundStyle(combo != nil && !session.isRecording ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 6)
            .frame(width: 72, height: 24)
            .background(
                session.isRecording
                    ? Color.accentColor.opacity(0.18)
                    : (combo != nil ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05)),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        session.isRecording
                            ? Color.accentColor
                            : (combo != nil ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.14)),
                        lineWidth: session.isRecording ? 1.5 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .fixedSize()
        .background(RecorderAnchorView(anchorBox: session.anchorBox))
        .onChange(of: store.activeRecorderID) { _, activeID in
            if session.isRecording && activeID != session.recorderID {
                session.stop(store: store)
            }
        }
        .onDisappear {
            session.stop(store: store)
        }
        .help("Click to filter by key combination. Press Escape to cancel, or Delete to clear.")
        .accessibilityIdentifier("filter.key")
        .accessibilityLabel("Filter by key")
        .accessibilityValue(session.isRecording ? "Recording" : (combo?.displayString ?? "None"))
    }
}

/// Multi-facet popover for chaining Source, Category / Action Type, State, and Modified filters in one open menu.
struct OmniboxFilterPopover: View {
    private enum CategoryDisplayMode {
        case mixed
        case system
        case appMenu
        case custom

        var isGrouped: Bool {
            self == .mixed
        }

        var heading: String {
            switch self {
            case .mixed: "Category"
            case .system: "System Group"
            case .appMenu: "Application"
            case .custom: "Action Type"
            }
        }

        var helper: String {
            switch self {
            case .mixed: "System group, target app, or custom action"
            case .system: "macOS System Settings shortcut section"
            case .appMenu: "App whose menu bar item is overridden"
            case .custom: "What the custom global hotkey triggers"
            }
        }

        var resetTitle: String {
            switch self {
            case .mixed: "All Categories"
            case .system: "All System Groups"
            case .appMenu: "Any Application"
            case .custom: "All Action Types"
            }
        }

        func emptyMessage(isConflicts: Bool) -> String {
            switch self {
            case .mixed:
                isConflicts ? "No shortcut conflicts in this view" : "No shortcuts in this view"
            case .system:
                isConflicts ? "No conflicting system shortcuts" : "No system shortcuts in this view"
            case .appMenu:
                isConflicts ? "No conflicting app menu shortcuts" : "No app menu shortcuts configured"
            case .custom:
                isConflicts ? "No conflicting custom hotkeys" : "No custom hotkeys created yet"
            }
        }
    }

    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    @Binding var isPresented: Bool
    let count: Int
    let totalCount: Int
    let isConflicts: Bool
    var recorderSession: RecorderSession? = nil

    private static let maxScrollHeight: CGFloat = 200

    private func categoryMode(for sidebar: SidebarItem, sourceFilter: ShortcutSourceFilter) -> CategoryDisplayMode {
        switch sidebar {
        case .systemAll, .systemCategory:
            return .system
        case .appMenusAll, .appMenuDomain:
            return .appMenu
        case .custom:
            return .custom
        case .all, .conflicts:
            switch sourceFilter {
            case .all: return .mixed
            case .system: return .system
            case .appMenu: return .appMenu
            case .custom: return .custom
            }
        }
    }

    private func sidebarScopeKey(for sidebar: SidebarItem) -> String {
        switch sidebar {
        case .all: "all"
        case .conflicts: "conflicts"
        case .systemAll: "systemAll"
        case .systemCategory(let category): "system.\(category)"
        case .appMenusAll: "appMenusAll"
        case .appMenuDomain(let domain): "appMenu.\(domain)"
        case .custom: "custom"
        }
    }

    private func resolvedCategoryItems(for sidebar: SidebarItem) -> [FilterCategoryItem] {
        let baseItems = store.availableFilterCategoryItems(
            for: sidebar.entryScope,
            sourceFilter: ui.sourceFilter
        )
        guard let activeCategory = ui.categoryFilter, !activeCategory.isEmpty else {
            return baseItems
        }
        guard !baseItems.contains(where: { $0.name == activeCategory }) else {
            return baseItems
        }
        let metadata: (kind: ShortcutCategoryKind, systemImage: String)
        if let existingInStore = store.availableFilterCategoryItems(for: .all)
            .first(where: { $0.name == activeCategory }) {
            metadata = (existingInStore.kind, existingInStore.systemImage)
        } else {
            metadata = ShortcutStore.inferredCategoryMetadata(for: activeCategory)
        }
        let synthesized = FilterCategoryItem(
            name: activeCategory,
            count: 0,
            kind: metadata.kind,
            systemImage: metadata.systemImage
        )
        return [synthesized] + baseItems
    }

    var body: some View {
        let sidebar = ui.sidebar ?? .all
        let showCategorySection = sidebar.showsCategoryFilter || ui.categoryFilter != nil
        let mode = categoryMode(for: sidebar, sourceFilter: ui.sourceFilter)
        let displayedItems = showCategorySection ? resolvedCategoryItems(for: sidebar) : []
        let groupedSections: [(kind: ShortcutCategoryKind, items: [FilterCategoryItem])] = mode.isGrouped
            ? ShortcutCategoryKind.allCases.compactMap { kind in
                let matching = displayedItems.filter { $0.kind == kind }
                return matching.isEmpty ? nil : (kind: kind, items: matching)
            }
            : []

        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Text("Filter Shortcuts")
                        .font(.headline)
                    Spacer()
                    Button("Reset") {
                        recorderSession?.stop(store: store)
                        recorderSession?.clearValidation()
                        ui.clearAllFilters()
                    }
                    .controlSize(.small)
                    .disabled(!ui.hasActiveFilters)
                    Button("Done") {
                        isPresented = false
                    }
                    .controlSize(.small)
                    .keyboardShortcut(.defaultAction)
                }

                if sidebar.showsModifiedFilter {
                    Button {
                        ui.modifiedOnly.toggle()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: ui.modifiedOnly ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(ui.modifiedOnly ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                                .accessibilityHidden(true)
                            Text("Modified")
                                .font(.callout.weight(ui.modifiedOnly ? .semibold : .regular))
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            ui.modifiedOnly ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(
                                    ui.modifiedOnly ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.10),
                                    lineWidth: 1
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("filter.modified")
                    .accessibilityValue(ui.modifiedOnly ? "On" : "Off")
                    .accessibilityAddTraits(ui.modifiedOnly ? .isSelected : [])
                }

                if sidebar.showsStateFilter {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("State")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            ForEach(ShortcutEnabledFilter.allCases) { option in
                                let isSelected = ui.enabledFilter == option
                                let title = option == .all ? "All" : option.displayLabel
                                Button {
                                    ui.enabledFilter = option
                                } label: {
                                    Text(title)
                                        .font(.caption.weight(isSelected ? .semibold : .medium))
                                        .foregroundStyle(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(
                                            isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05),
                                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .strokeBorder(
                                                    isSelected ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.10),
                                                    lineWidth: 1
                                                )
                                        )
                                }
                                .buttonStyle(.plain)
                                .fixedSize()
                                .accessibilityIdentifier("filter.state.\(option.rawValue)")
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                        }
                    }
                }

                if sidebar.showsSourceFilter {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Source")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            ForEach(ShortcutSourceFilter.allCases) { option in
                                let isSelected = ui.sourceFilter == option
                                let title = option == .all ? "All" : option.chipLabel
                                Button {
                                    ui.sourceFilter = option
                                    if let activeCategory = ui.categoryFilter {
                                        let compatible = store.availableFilterCategories(
                                            for: sidebar.entryScope,
                                            sourceFilter: option
                                        )
                                        if !compatible.contains(where: { $0.name == activeCategory }) {
                                            ui.categoryFilter = nil
                                        }
                                    }
                                } label: {
                                    Text(title)
                                        .font(.caption.weight(isSelected ? .semibold : .medium))
                                        .foregroundStyle(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(
                                            isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05),
                                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .strokeBorder(
                                                    isSelected ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.10),
                                                    lineWidth: 1
                                                )
                                        )
                                }
                                .buttonStyle(.plain)
                                .fixedSize()
                                .accessibilityIdentifier("filter.source.\(option.rawValue)")
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                        }
                    }
                }

                if showCategorySection {
                    VStack(alignment: .leading, spacing: 6) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mode.heading)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text(mode.helper)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }

                        if displayedItems.isEmpty {
                            HStack(spacing: 8) {
                                Image(systemName: "tray")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                                Text(mode.emptyMessage(isConflicts: sidebar == .conflicts))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 38)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                Color.primary.opacity(0.035),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                            )
                            .accessibilityIdentifier("filter.category.empty")
                        } else {
                            let rowCount = 1 + displayedItems.count
                            let headerCount = mode.isGrouped ? groupedSections.count : 0
                            let elementCount = rowCount + headerCount
                            let naturalHeight = CGFloat(rowCount) * 26
                                + CGFloat(headerCount) * 20
                                + CGFloat(max(0, elementCount - 1)) * 2
                            let scrollHeight = min(naturalHeight, Self.maxScrollHeight)

                            ScrollView {
                                VStack(alignment: .leading, spacing: 2) {
                                    categoryResetRow(
                                        title: mode.resetTitle,
                                        isSelected: ui.categoryFilter == nil
                                    ) {
                                        ui.categoryFilter = nil
                                    }

                                    if mode.isGrouped {
                                        ForEach(groupedSections, id: \.kind) { section in
                                            categoryGroupHeader(section.kind.sectionTitle.uppercased())
                                            ForEach(section.items) { item in
                                                categoryItemRow(
                                                    item,
                                                    isSelected: ui.categoryFilter == item.name
                                                ) {
                                                    ui.categoryFilter = (ui.categoryFilter == item.name) ? nil : item.name
                                                }
                                            }
                                        }
                                    } else {
                                        ForEach(displayedItems) { item in
                                            categoryItemRow(
                                                item,
                                                isSelected: ui.categoryFilter == item.name
                                            ) {
                                                ui.categoryFilter = (ui.categoryFilter == item.name) ? nil : item.name
                                            }
                                        }
                                    }
                                }
                                .padding(.trailing, 14)
                            }
                            .frame(height: scrollHeight)
                            .id("\(sidebarScopeKey(for: sidebar))-\(ui.sourceFilter.rawValue)")
                        }
                    }
                }
            }
            .padding(14)

            Divider()

            popoverStatusFooter(sidebar: sidebar)
        }
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func categoryGroupHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .padding(.leading, 8)
            .padding(.top, 2)
            .frame(maxWidth: .infinity, minHeight: 20, maxHeight: 20, alignment: .leading)
    }

    private func categoryResetRow(
        title: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 12)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.callout.weight(isSelected ? .medium : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .contentShape(Rectangle())
            .background(
                isSelected ? Color.accentColor.opacity(0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("filter.category.all")
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func categoryItemRow(
        _ item: FilterCategoryItem,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 12)
                    .accessibilityHidden(true)
                Image(systemName: item.systemImage)
                    .font(.caption)
                    .foregroundStyle(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                    .frame(width: 15)
                    .accessibilityHidden(true)
                Text(item.name)
                    .font(.callout.weight(isSelected ? .medium : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
                Text("\(item.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(
                        isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                    )
                    .fixedSize()
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .contentShape(Rectangle())
            .background(
                isSelected ? Color.accentColor.opacity(0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("filter.category.\(item.name)")
        .accessibilityLabel("\(item.name), \(item.count)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func activeFacetSummary(for sidebar: SidebarItem) -> String {
        guard ui.hasActiveFilters else {
            return isConflicts ? "All conflicts" : "All shortcuts"
        }
        var parts: [String] = []
        if sidebar.showsSourceFilter && ui.sourceFilter != .all {
            parts.append(ui.sourceFilter.chipLabel)
        }
        if let category = ui.categoryFilter, !category.isEmpty {
            parts.append(category)
        }
        if sidebar.showsStateFilter && ui.enabledFilter != .all {
            parts.append(ui.enabledFilter.chipLabel)
        }
        if sidebar.showsModifiedFilter && ui.modifiedOnly {
            parts.append("Modified")
        }
        if let combo = ui.comboFilter {
            parts.append(combo.displayString)
        }
        let trimmedQuery = ui.filterCriteria.trimmedQuery
        if !trimmedQuery.isEmpty {
            parts.append("“\(trimmedQuery)”")
        }
        if parts.isEmpty {
            if ui.enabledFilter != .all {
                parts.append(ui.enabledFilter.chipLabel)
            }
            if ui.modifiedOnly {
                parts.append("Modified")
            }
        }
        return parts.isEmpty ? (isConflicts ? "All conflicts" : "All shortcuts") : parts.joined(separator: " · ")
    }

    private func popoverStatusFooter(sidebar: SidebarItem) -> some View {
        let summary = activeFacetSummary(for: sidebar)
        let idleNoun = isConflicts
            ? (totalCount == 1 ? "conflict" : "conflicts")
            : (totalCount == 1 ? "shortcut" : "shortcuts")
        let matchWord = (totalCount == 1 && count == 1) ? "match" : "matches"

        return HStack(alignment: .center, spacing: 8) {
            Text(summary)
                .font(.caption)
                .foregroundStyle(ui.hasActiveFilters ? .secondary : .tertiary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 6)

            if ui.hasActiveFilters {
                let activeColor: Color = count == 0 ? .orange : .accentColor
                (Text("\(count)")
                    .fontWeight(.semibold)
                    .foregroundStyle(activeColor)
                    + Text(" of \(totalCount) \(matchWord)")
                    .foregroundStyle(count == 0 ? Color.orange : Color.secondary))
                    .font(.caption.monospacedDigit())
                    .fixedSize()
                    .accessibilityIdentifier("filter.popover.count")
            } else {
                Text("All \(totalCount) \(idleNoun)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .accessibilityIdentifier("filter.popover.count")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 26)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.03))
    }
}
