import Foundation

/// A set of enabled shortcuts that share the same key combo in an overlapping scope.
struct ConflictGroup: Identifiable, Hashable, Sendable {
    let combo: KeyCombo
    /// nil = involves a global shortcut; otherwise the single app domain where the clash happens.
    let scope: String?
    let entries: [ShortcutEntry]

    var id: String { "\(combo.keyCode)-\(combo.modifiers.rawValue)-\(scope ?? "*")" }
}

enum ConflictDetector {
    /// Two entries clash if either is global, or both are scoped to the same app.
    static func overlaps(_ a: String?, _ b: String?) -> Bool { a == nil || b == nil || a == b }

    static func detect(_ entries: [ShortcutEntry]) -> [ConflictGroup] {
        var byCombo: [KeyCombo: [ShortcutEntry]] = [:]
        for entry in entries where entry.isEnabled {
            guard let combo = entry.combo else { continue }
            byCombo[combo, default: []].append(entry)
        }

        var groups: [ConflictGroup] = []
        for (combo, items) in byCombo where items.count > 1 {
            if items.contains(where: { $0.conflictScope == nil }) {
                groups.append(ConflictGroup(combo: combo, scope: nil, entries: items.sorted { $0.title < $1.title }))
            } else {
                for (scope, scoped) in Dictionary(grouping: items, by: \.conflictScope) where scoped.count > 1 {
                    groups.append(ConflictGroup(combo: combo, scope: scope, entries: scoped.sorted { $0.title < $1.title }))
                }
            }
        }
        return groups.sorted { ($0.entries.first?.title ?? "") < ($1.entries.first?.title ?? "") }
    }

    /// Entries that would clash with `combo` used in `scope` (excluding the entry being edited).
    static func conflicts(for combo: KeyCombo, scope: String?, excluding id: String?, in entries: [ShortcutEntry]) -> [ShortcutEntry] {
        entries.filter { $0.id != id && $0.isEnabled && $0.combo == combo && overlaps($0.conflictScope, scope) }
    }
}
