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

/// Single-row omnibox housing search, key capture, and the multi-facet filter popover.
struct OmniboxFilterBar: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui

    let count: Int
    let isConflicts: Bool
    let recorderSession: RecorderSession

    @State private var isSearchFocused = false
    @State private var isFilterPopoverPresented = false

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

        HStack(alignment: .center, spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isSearchFocused ? Color.accentColor : .secondary)
                .accessibilityHidden(true)

            InlineSearchField(
                text: $ui.searchText,
                placeholder: "Search name, category, or key symbol… (⌘F)",
                focusNonce: ui.searchFocusNonce,
                minFieldWidth: 180,
                onFocusChange: { isSearchFocused = $0 }
            )
            .frame(minWidth: 180, maxWidth: .infinity)

            Divider()
                .frame(height: 16)

            OmniboxKeyFilterButton(
                combo: $ui.comboFilter,
                session: recorderSession
            )

            filterMenuButton(activeFacetCount: activeFacets)

            if ui.hasActiveFilters {
                Button("Clear") {
                    recorderSession.stop(store: store)
                    recorderSession.clearValidation()
                    ui.clearAllFilters()
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 4)
                .frame(height: 24)
                .fixedSize()
                .accessibilityIdentifier("filter.clear")
                .help("Clear all active filters")
            }

            Text(MainView.filterCountLabel(count: count, isConflicts: isConflicts))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .fixedSize()
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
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
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func filterMenuButton(activeFacetCount: Int) -> some View {
        let isActive = activeFacetCount > 0 || isFilterPopoverPresented
        let title = activeFacetCount > 0 ? "Filter (\(activeFacetCount))" : "+ Filter"
        return Button {
            isFilterPopoverPresented.toggle()
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.caption.weight(isActive ? .semibold : .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(isActive ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(isActive ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
            .padding(.horizontal, 8)
            .frame(height: 24)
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
            OmniboxFilterPopover(isPresented: $isFilterPopoverPresented)
                .environment(store)
                .environment(ui)
        }
    }
}

/// Fixed-width key-capture button inside `OmniboxFilterBar` (`76x24`) guaranteeing zero shift during recording.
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
            .padding(.horizontal, 7)
            .frame(width: 76, height: 24)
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
private struct OmniboxFilterPopover: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    @Binding var isPresented: Bool

    var body: some View {
        let sidebar = ui.sidebar ?? .all
        let categories = store.availableFilterCategories(for: sidebar.entryScope, sourceFilter: ui.sourceFilter)
        let showCategorySection = categories.count > 1 || ui.categoryFilter != nil

        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("Filter Shortcuts")
                    .font(.headline)
                Spacer()
                Button("Reset") {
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
                let heading = (sidebar == .custom || ui.sourceFilter == .custom) ? "Action Type" : "Category"
                VStack(alignment: .leading, spacing: 6) {
                    Text(heading)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            categoryRow(
                                title: "All",
                                isSelected: ui.categoryFilter == nil,
                                identifier: "filter.category.all"
                            ) {
                                ui.categoryFilter = nil
                            }

                            ForEach(categories, id: \.name) { item in
                                categoryRow(
                                    title: "\(item.name) (\(item.count))",
                                    isSelected: ui.categoryFilter == item.name,
                                    identifier: "filter.category.\(item.name)"
                                ) {
                                    ui.categoryFilter = (ui.categoryFilter == item.name) ? nil : item.name
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 165)
                }
            }
        }
        .padding(14)
        .frame(width: 320)
    }

    private func categoryRow(
        title: String,
        isSelected: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: isSelected ? "checkmark" : "")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 12)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.callout.weight(isSelected ? .medium : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .background(
                isSelected ? Color.accentColor.opacity(0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
