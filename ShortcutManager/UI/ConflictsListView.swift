import SwiftUI

struct ConflictsListView: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui

    private var filteredGroups: [ConflictGroup] {
        store.filteredConflictGroups(criteria: ui.filterCriteria)
    }

    private var entrySelection: Binding<String?> {
        Binding(
            get: { ui.selectedEntryID },
            set: { ui.requestSelectEntry($0) }
        )
    }

    var body: some View {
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
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(entry.title)
                                    .fontWeight(.medium)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 8)
                                Text("\(entry.source.kindName) • \(store.displayCategory(for: entry))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .accessibilityElement(children: .combine)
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
                    }
                }
            }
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
