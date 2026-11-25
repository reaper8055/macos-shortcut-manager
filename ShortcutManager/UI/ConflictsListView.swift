import SwiftUI

struct ConflictsListView: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui

    private var filteredGroups: [ConflictGroup] {
        let q = ui.searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty || ui.comboFilter != nil else { return store.conflictGroups }
        return store.conflictGroups.filter { group in
            group.entries.contains { $0.matches(query: q, comboFilter: ui.comboFilter) }
        }
    }

    var body: some View {
        @Bindable var ui = ui
        if store.conflictGroups.isEmpty {
            ContentUnavailableView(
                "No Shortcut Conflicts",
                systemImage: "checkmark.seal.fill",
                description: Text("Every enabled shortcut has a unique key combination within its scope.")
            )
        } else if filteredGroups.isEmpty {
            if ui.searchText.trimmingCharacters(in: .whitespaces).isEmpty, let combo = ui.comboFilter {
                ContentUnavailableView(
                    "No Matching Conflicts",
                    systemImage: "keyboard",
                    description: Text("No conflicts match the key combination \(combo.displayString).")
                )
            } else {
                ContentUnavailableView.search(text: ui.searchText)
            }
        } else {
            List(selection: $ui.selectedEntryID) {
                ForEach(filteredGroups) { group in
                    Section {
                        ForEach(group.entries) { entry in
                            HStack {
                                Text(entry.title)
                                    .fontWeight(.medium)
                                Spacer()
                                Text("\(entry.source.kindName) • \(entry.category)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .tag(entry.id)
                        }
                    } header: {
                        HStack {
                            Label(group.combo.displayString, systemImage: "exclamationmark.triangle.fill")
                                .font(.system(.headline, design: .monospaced))
                                .foregroundStyle(.orange)
                                .accessibilityLabel("Conflict on \(group.combo.displayString)")
                            Text(group.scope.map { "in \(InstalledApps.displayName(for: $0))" } ?? "Global conflict")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}
