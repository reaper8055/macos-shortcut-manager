import Foundation
import SwiftUI

/// Sort comparator behind the main shortcuts `Table` column headers.
///
/// An empty `sortOrder` keeps the natural catalog order. Entries without a key combination always
/// sort last, in both directions, so an unassigned shortcut never leads the list.
struct ShortcutSortComparator: SortComparator, Hashable, Sendable {
    /// Display-aware sort key for a `KeyCombo`: primary key label (natural numeric order, e.g. F2 < F10),
    /// then modifier count, then canonical modifier bitmask.
    struct ComboSortKey: Comparable, Hashable, Sendable {
        let keyLabel: String
        let modifierCount: Int
        let modifiersRawValue: Int

        static func < (lhs: ComboSortKey, rhs: ComboSortKey) -> Bool {
            compare(lhs, rhs) == .orderedAscending
        }

        static func compare(_ lhs: ComboSortKey, _ rhs: ComboSortKey) -> ComparisonResult {
            let labelOrder = lhs.keyLabel.localizedStandardCompare(rhs.keyLabel)
            if labelOrder != .orderedSame { return labelOrder }
            if lhs.modifierCount != rhs.modifierCount {
                return lhs.modifierCount < rhs.modifierCount ? .orderedAscending : .orderedDescending
            }
            if lhs.modifiersRawValue != rhs.modifiersRawValue {
                return lhs.modifiersRawValue < rhs.modifiersRawValue ? .orderedAscending : .orderedDescending
            }
            return .orderedSame
        }
    }

    enum Field: Hashable, Sendable {
        case shortcut
        case name
        case source
        case category
        /// Forward = enabled rows first.
        case enabled
    }

    typealias Compared = ShortcutEntry

    var field: Field
    var order: SortOrder = .forward

    init(_ field: Field, order: SortOrder = .forward) {
        self.field = field
        self.order = order
    }

    /// Entry-only comparison (no keyboard layout / store lookups). `ShortcutTableSorting` uses
    /// `compare(_:_:shortcutKey:categoryKey:)` with layout-resolved keys instead.
    func compare(_ lhs: ShortcutEntry, _ rhs: ShortcutEntry) -> ComparisonResult {
        compare(
            lhs,
            rhs,
            shortcutKey: { entry in
                entry.combo.map {
                    ComboSortKey(
                        keyLabel: String(format: "%05d", Int($0.keyCode)),
                        modifierCount: $0.modifiers.symbolList.count,
                        modifiersRawValue: $0.modifiers.rawValue
                    )
                }
            },
            categoryKey: { $0.category }
        )
    }

    func compare(
        _ lhs: ShortcutEntry,
        _ rhs: ShortcutEntry,
        shortcutKey: (ShortcutEntry) -> ComboSortKey?,
        categoryKey: (ShortcutEntry) -> String
    ) -> ComparisonResult {
        let result: ComparisonResult
        switch field {
        case .shortcut:
            switch (shortcutKey(lhs), shortcutKey(rhs)) {
            case (nil, nil):
                return .orderedSame
            case (nil, _?):
                // Missing combos sort last regardless of direction.
                return .orderedDescending
            case (_?, nil):
                return .orderedAscending
            case let (left?, right?):
                result = ComboSortKey.compare(left, right)
            }
        case .name:
            result = lhs.title.localizedStandardCompare(rhs.title)
        case .source:
            result = lhs.source.kindName.localizedStandardCompare(rhs.source.kindName)
        case .category:
            result = categoryKey(lhs).localizedStandardCompare(categoryKey(rhs))
        case .enabled:
            result = switch (lhs.isEnabled, rhs.isEnabled) {
            case (true, false): .orderedAscending
            case (false, true): .orderedDescending
            default: .orderedSame
            }
        }
        guard order == .reverse else { return result }
        return switch result {
        case .orderedAscending: .orderedDescending
        case .orderedDescending: .orderedAscending
        case .orderedSame: .orderedSame
        }
    }
}

@MainActor
enum ShortcutTableSorting {
    /// Applies `comparators` to `entries` (stable; ties keep the incoming order). An empty comparator
    /// list returns `entries` untouched so the natural catalog order is preserved.
    static func sorted(
        _ entries: [ShortcutEntry],
        using comparators: [ShortcutSortComparator],
        categoryName: (ShortcutEntry) -> String
    ) -> [ShortcutEntry] {
        guard !comparators.isEmpty, entries.count > 1 else { return entries }
        let layout = KeyboardLayout.shared
        var comboKeys: [String: ShortcutSortComparator.ComboSortKey] = [:]
        var categories: [String: String] = [:]
        for entry in entries {
            if let combo = entry.combo {
                comboKeys[entry.id] = ShortcutSortComparator.ComboSortKey(
                    keyLabel: combo.keyName(layout: layout),
                    modifierCount: combo.modifiers.symbolList.count,
                    modifiersRawValue: combo.modifiers.rawValue
                )
            }
            categories[entry.id] = categoryName(entry)
        }
        let shortcutKey: (ShortcutEntry) -> ShortcutSortComparator.ComboSortKey? = { comboKeys[$0.id] }
        let categoryKey: (ShortcutEntry) -> String = { categories[$0.id] ?? $0.category }

        return entries.enumerated().sorted { left, right in
            for comparator in comparators {
                let result = comparator.compare(
                    left.element,
                    right.element,
                    shortcutKey: shortcutKey,
                    categoryKey: categoryKey
                )
                if result != .orderedSame { return result == .orderedAscending }
            }
            return left.offset < right.offset
        }
        .map(\.element)
    }
}
