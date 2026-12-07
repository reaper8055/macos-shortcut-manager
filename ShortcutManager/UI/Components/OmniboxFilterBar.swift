import AppKit
import SwiftUI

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
                    placeholder: recorderSession.isRecording
                        ? "Press shortcut… (Esc cancel, ⌫ clear)"
                        : "Search name, category, or key symbol… (⌘F)",
                    focusNonce: ui.searchFocusNonce,
                    resignFocus: isFilterPopoverPresented,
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
                .fill(DesignTokens.Border.control)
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
            RoundedRectangle(token: DesignTokens.Radius.omnibox)
                .fill(DesignTokens.Surface.omnibox)
        )
        .overlay(
            RoundedRectangle(token: DesignTokens.Radius.omnibox)
                .strokeBorder(
                    DesignTokens.Border.omnibox(isFocused: isFocusedOrRecording),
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
                .foregroundStyle(count == 0 ? Color.secondary : Color.primary)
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
                DesignTokens.Surface.activeControl(isActive),
                in: RoundedRectangle(token: DesignTokens.Radius.chip)
            )
            .overlay(
                RoundedRectangle(token: DesignTokens.Radius.chip)
                    .strokeBorder(DesignTokens.Border.activeControl(isActive), lineWidth: 1)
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
        DesignTokens.ClearPill.foreground(for: colorScheme)
    }

    private var fillColor: Color {
        DesignTokens.ClearPill.fill(for: colorScheme, isHovered: isHovered)
    }

    private var strokeColor: Color {
        DesignTokens.ClearPill.stroke(for: colorScheme, isHovered: isHovered)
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
                    ? Color.accentColor.opacity(DesignTokens.Opacity.focusedFill)
                    : DesignTokens.Surface.activeControl(combo != nil),
                in: RoundedRectangle(token: DesignTokens.Radius.chip)
            )
            .overlay(
                RoundedRectangle(token: DesignTokens.Radius.chip)
                    .strokeBorder(
                        session.isRecording
                            ? Color.accentColor
                            : DesignTokens.Border.activeControl(combo != nil),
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
