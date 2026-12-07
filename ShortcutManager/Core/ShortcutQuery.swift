import Foundation

/// Which slice of the shortcut catalogue a list / count is computed over.
enum ShortcutEntryScope: Hashable, Sendable {
    case all
    case conflicts
    case systemAll
    case systemCategory(String)
    case appMenusAll
    case appMenuDomain(String)
    case custom
}

/// Pure, value-typed read model over the shortcut catalogue. `ShortcutStore` builds one from its cached
/// derived state and delegates scope / filter / category queries to it, so everything here is
/// deterministic and unit-testable without a store, a backend or the main actor.
struct ShortcutQuery: Sendable {
    var allEntries: [ShortcutEntry]
    var systemEntries: [ShortcutEntry]
    var appMenuEntries: [ShortcutEntry]
    var customEntries: [ShortcutEntry]
    var conflictGroups: [ConflictGroup]
    var conflictingIDs: Set<String>
    /// Action kind of every custom hotkey, keyed by hotkey id (drives display category + icon of custom entries).
    var customActionKinds: [UUID: HotkeyAction.Kind]

    init(
        systemEntries: [ShortcutEntry],
        appMenuEntries: [ShortcutEntry],
        customEntries: [ShortcutEntry],
        conflictGroups: [ConflictGroup],
        conflictingIDs: Set<String>,
        customActionKinds: [UUID: HotkeyAction.Kind],
        allEntries: [ShortcutEntry]? = nil
    ) {
        self.systemEntries = systemEntries
        self.appMenuEntries = appMenuEntries
        self.customEntries = customEntries
        self.conflictGroups = conflictGroups
        self.conflictingIDs = conflictingIDs
        self.customActionKinds = customActionKinds
        self.allEntries = allEntries ?? (systemEntries + appMenuEntries + customEntries)
    }

    static let empty = ShortcutQuery(
        systemEntries: [],
        appMenuEntries: [],
        customEntries: [],
        conflictGroups: [],
        conflictingIDs: [],
        customActionKinds: [:]
    )

    /// Display category shown in tables and category filter menus (action kind label for custom hotkeys).
    func displayCategory(for entry: ShortcutEntry) -> String {
        if case .custom(let id) = entry.source, let kind = customActionKinds[id] {
            return kind.label
        }
        return entry.category
    }

    func baseEntries(for scope: ShortcutEntryScope) -> [ShortcutEntry] {
        switch scope {
        case .all:
            allEntries
        case .conflicts:
            allEntries.filter { conflictingIDs.contains($0.id) }
        case .systemAll:
            systemEntries
        case .systemCategory(let category):
            systemEntries.filter { $0.category == category }
        case .appMenusAll:
            appMenuEntries
        case .appMenuDomain(let domain):
            appMenuEntries.filter {
                if case .appMenu(let d, _) = $0.source { return d == domain }
                return false
            }
        case .custom:
            customEntries
        }
    }

    /// Category / action-kind filter options (with counts and presentation metadata) for `scope` narrowed by `sourceFilter`.
    func availableFilterCategoryItems(
        for scope: ShortcutEntryScope,
        sourceFilter: ShortcutSourceFilter = .all
    ) -> [FilterCategoryItem] {
        var buckets: [String: (count: Int, kind: ShortcutCategoryKind, systemImage: String)] = [:]
        for entry in baseEntries(for: scope) where sourceFilter.matches(entry.source) {
            let name = displayCategory(for: entry)
            if var existing = buckets[name] {
                existing.count += 1
                buckets[name] = existing
            } else {
                var customKind: HotkeyAction.Kind?
                if case .custom(let id) = entry.source { customKind = customActionKinds[id] }
                let metadata = CategoryPresentation.metadata(
                    for: entry.source,
                    displayName: name,
                    customActionKind: customKind
                )
                buckets[name] = (count: 1, kind: metadata.kind, systemImage: metadata.systemImage)
            }
        }
        return buckets
            .map { key, value in
                FilterCategoryItem(name: key, count: value.count, kind: value.kind, systemImage: value.systemImage)
            }
            .sorted {
                let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
                if cmp == .orderedSame {
                    return $0.name < $1.name
                }
                return cmp == .orderedAscending
            }
    }

    func filteredEntries(
        scope: ShortcutEntryScope = .all,
        criteria: ShortcutFilterCriteria,
        layout: KeyboardLayout
    ) -> [ShortcutEntry] {
        let base = baseEntries(for: scope)
        if criteria.isEmpty {
            return base
        }
        return base.filter { matches($0, criteria: criteria, layout: layout) }
    }

    func filteredConflictGroups(
        criteria: ShortcutFilterCriteria,
        layout: KeyboardLayout
    ) -> [ConflictGroup] {
        guard !criteria.isEmpty else { return conflictGroups }
        return conflictGroups.filter { group in
            group.entries.contains { matches($0, criteria: criteria, layout: layout) }
        }
    }

    private func matches(
        _ entry: ShortcutEntry,
        criteria: ShortcutFilterCriteria,
        layout: KeyboardLayout
    ) -> Bool {
        guard criteria.sourceFilter.matches(entry.source) else { return false }
        if let categoryFilter = criteria.categoryFilter, !categoryFilter.isEmpty {
            guard displayCategory(for: entry) == categoryFilter else { return false }
        }
        guard criteria.enabledFilter.matches(isEnabled: entry.isEnabled) else { return false }
        if criteria.modifiedOnly && !entry.isCustomized { return false }

        let additionalCategory: String? = if case .custom = entry.source {
            displayCategory(for: entry)
        } else {
            nil
        }
        return entry.matches(
            query: criteria.trimmedQuery,
            comboFilter: criteria.comboFilter,
            additionalSearchCategory: additionalCategory,
            layout: layout
        )
    }
}
