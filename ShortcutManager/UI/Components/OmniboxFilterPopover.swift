import SwiftUI

/// What the Category facet lists for the current sidebar scope / Source chip.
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

/// Multi-facet popover for chaining Source, Category / Action Type, State, and Modified filters in one open menu.
struct OmniboxFilterPopover: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    @Binding var isPresented: Bool
    let count: Int
    let totalCount: Int
    let isConflicts: Bool
    var recorderSession: RecorderSession? = nil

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
            metadata = CategoryPresentation.inferredMetadata(for: activeCategory)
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

        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                headerRow

                if sidebar.showsModifiedFilter {
                    modifiedToggle
                }

                if sidebar.showsStateFilter {
                    stateFacet
                }

                if sidebar.showsSourceFilter {
                    sourceFacet(sidebar: sidebar)
                }

                if showCategorySection {
                    categoryFacet(
                        sidebar: sidebar,
                        mode: mode,
                        displayedItems: displayedItems
                    )
                }
            }
            .padding(14)

            Divider()

            popoverStatusFooter(sidebar: sidebar)
        }
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Header & facets

    private var headerRow: some View {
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
    }

    private var modifiedToggle: some View {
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
                DesignTokens.Surface.activeControl(ui.modifiedOnly),
                in: RoundedRectangle(token: DesignTokens.Radius.control)
            )
            .overlay(
                RoundedRectangle(token: DesignTokens.Radius.control)
                    .strokeBorder(
                        ui.modifiedOnly
                            ? Color.accentColor.opacity(DesignTokens.Opacity.activeBorder)
                            : DesignTokens.Border.chip,
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("filter.modified")
        .accessibilityValue(ui.modifiedOnly ? "On" : "Off")
        .accessibilityAddTraits(ui.modifiedOnly ? .isSelected : [])
    }

    private var stateFacet: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("State")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            HStack(spacing: 6) {
                ForEach(ShortcutEnabledFilter.allCases) { option in
                    FilterChipButton(
                        title: option == .all ? "All" : option.displayLabel,
                        isSelected: ui.enabledFilter == option,
                        identifier: "filter.state.\(option.rawValue)"
                    ) {
                        ui.enabledFilter = option
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("State")
        }
    }

    private func sourceFacet(sidebar: SidebarItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Source")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            HStack(spacing: 6) {
                ForEach(ShortcutSourceFilter.allCases) { option in
                    FilterChipButton(
                        title: option == .all ? "All" : option.chipLabel,
                        isSelected: ui.sourceFilter == option,
                        identifier: "filter.source.\(option.rawValue)"
                    ) {
                        ui.sourceFilter = option
                        if let activeCategory = ui.categoryFilter {
                            let compatible = store.availableFilterCategoryItems(
                                for: sidebar.entryScope,
                                sourceFilter: option
                            )
                            if !compatible.contains(where: { $0.name == activeCategory }) {
                                ui.categoryFilter = nil
                            }
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Source")
        }
    }

    private func categoryFacet(
        sidebar: SidebarItem,
        mode: CategoryDisplayMode,
        displayedItems: [FilterCategoryItem]
    ) -> some View {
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
                    DesignTokens.Surface.emptyState,
                    in: RoundedRectangle(token: DesignTokens.Radius.control)
                )
                .overlay(
                    RoundedRectangle(token: DesignTokens.Radius.control)
                        .strokeBorder(DesignTokens.Border.hairline, lineWidth: 1)
                )
                .accessibilityIdentifier("filter.category.empty")
            } else {
                CategoryDirectoryScrollList(
                    scopeID: "\(sidebarScopeKey(for: sidebar))-\(ui.sourceFilter.rawValue)",
                    isGrouped: mode.isGrouped,
                    resetTitle: mode.resetTitle,
                    items: displayedItems,
                    selectedCategory: ui.categoryFilter,
                    onSelect: { ui.categoryFilter = $0 }
                )
            }
        }
    }

    // MARK: Footer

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
        .background(DesignTokens.Surface.footer)
    }
}

/// Finder-style category directory: a reset row followed by (optionally grouped) category rows.
///
/// Height is resolved explicitly (`min(resolved, 200)` applied with `.frame(height:)`) rather than via
/// `.frame(maxHeight: 200)` or `ViewThatFits`: inside AppKit's `_NSPopoverWindow` those collapse the
/// backing `NSScrollView` to 0pt. The resolved height is the measured natural height of the inner
/// `VStack` (via `onGeometryChange`), seeded by an estimate from `@ScaledMetric` row / header minimums so
/// the first layout pass is already correct.
private struct CategoryDirectoryScrollList: View {
    private static let maxScrollHeight: CGFloat = 200
    private static let rowSpacing: CGFloat = 2

    private struct Measurement: Equatable {
        let signature: Int
        let height: CGFloat
    }

    @ScaledMetric(relativeTo: .callout) private var rowHeight: CGFloat = 26
    @ScaledMetric(relativeTo: .caption2) private var headerHeight: CGFloat = 20
    @State private var measurement: Measurement?

    /// `"<scopeKey>-<sourceFilter>"`: recreates the `NSScrollView` when the list changes scope.
    let scopeID: String
    let isGrouped: Bool
    let resetTitle: String
    let items: [FilterCategoryItem]
    let selectedCategory: String?
    let onSelect: (String?) -> Void

    private var groupedSections: [(kind: ShortcutCategoryKind, items: [FilterCategoryItem])] {
        guard isGrouped else { return [] }
        return ShortcutCategoryKind.allCases.compactMap { kind in
            let matching = items.filter { $0.kind == kind }
            return matching.isEmpty ? nil : (kind: kind, items: matching)
        }
    }

    private var rowCount: Int { 1 + items.count }

    private var headerCount: Int { isGrouped ? groupedSections.count : 0 }

    /// Identifies the list shape so a stale measurement is never applied to a different list.
    private var signature: Int {
        rowCount * 1_000 + headerCount
    }

    private var estimatedHeight: CGFloat {
        let elementCount = rowCount + headerCount
        return CGFloat(rowCount) * rowHeight
            + CGFloat(headerCount) * headerHeight
            + CGFloat(max(0, elementCount - 1)) * Self.rowSpacing
    }

    private var resolvedHeight: CGFloat {
        let natural: CGFloat
        if let measurement, measurement.signature == signature, measurement.height > 0 {
            natural = measurement.height
        } else {
            natural = estimatedHeight
        }
        return min(max(natural, rowHeight), Self.maxScrollHeight)
    }

    var body: some View {
        let sections = groupedSections
        let currentSignature = signature

        ScrollView {
            VStack(alignment: .leading, spacing: Self.rowSpacing) {
                resetRow

                if isGrouped {
                    ForEach(sections, id: \.kind) { section in
                        groupHeader(section.kind.sectionTitle.uppercased())
                        ForEach(section.items) { item in
                            itemRow(item)
                        }
                    }
                } else {
                    ForEach(items) { item in
                        itemRow(item)
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                measurement = Measurement(signature: currentSignature, height: height)
            }
            .padding(.trailing, 14)
        }
        .frame(height: resolvedHeight)
        .id(scopeID)
    }

    private func groupHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .padding(.leading, 8)
            .padding(.top, 2)
            .frame(maxWidth: .infinity, minHeight: headerHeight, maxHeight: headerHeight, alignment: .leading)
    }

    private var resetRow: some View {
        let isSelected = selectedCategory == nil
        return Button {
            onSelect(nil)
        } label: {
            HStack(spacing: 7) {
                checkmark(isSelected: isSelected)
                Text(resetTitle)
                    .font(.callout.weight(isSelected ? .medium : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
            }
            .padding(.horizontal, 8)
            .frame(height: rowHeight)
            .contentShape(Rectangle())
            .background(
                DesignTokens.Surface.row(isSelected: isSelected),
                in: RoundedRectangle(token: DesignTokens.Radius.chip)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("filter.category.all")
        .accessibilityLabel(resetTitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func itemRow(_ item: FilterCategoryItem) -> some View {
        let isSelected = selectedCategory == item.name
        return Button {
            onSelect(isSelected ? nil : item.name)
        } label: {
            HStack(spacing: 7) {
                checkmark(isSelected: isSelected)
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
                        DesignTokens.Surface.countBadge(isSelected: isSelected),
                        in: RoundedRectangle(token: DesignTokens.Radius.micro)
                    )
                    .fixedSize()
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 8)
            .frame(height: rowHeight)
            .contentShape(Rectangle())
            .background(
                DesignTokens.Surface.row(isSelected: isSelected),
                in: RoundedRectangle(token: DesignTokens.Radius.chip)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("filter.category.\(item.name)")
        .accessibilityLabel("\(item.name), \(item.count)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func checkmark(isSelected: Bool) -> some View {
        Image(systemName: "checkmark")
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .opacity(isSelected ? 1 : 0)
            .frame(width: 12)
            .accessibilityHidden(true)
    }
}
