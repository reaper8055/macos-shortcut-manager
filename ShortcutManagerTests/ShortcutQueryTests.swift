import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

/// Pure `ShortcutQuery` tests: no store, backend or main actor involved.
final class ShortcutQueryTests: XCTestCase {
    private let layout = KeyboardLayout(charsByKeyCode: [:])

    private let hotkeyCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_T), modifiers: [.control, .option])
    private let sharedCombo = KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command])

    private let shellID = UUID()
    private let launchID = UUID()
    private let disabledShellID = UUID()

    private func systemEntry(
        _ id: Int,
        title: String,
        category: String,
        combo: KeyCombo? = nil,
        enabled: Bool = true,
        customized: Bool = false
    ) -> ShortcutEntry {
        ShortcutEntry(
            source: .system(id: id),
            title: title,
            category: category,
            combo: combo,
            isEnabled: enabled,
            isCustomized: customized
        )
    }

    private func menuEntry(domain: String, title: String, category: String, combo: KeyCombo?) -> ShortcutEntry {
        ShortcutEntry(
            source: .appMenu(domain: domain, menuTitle: title),
            title: title,
            category: category,
            combo: combo,
            isEnabled: true
        )
    }

    private func customEntry(_ id: UUID, title: String, combo: KeyCombo?, enabled: Bool = true) -> ShortcutEntry {
        ShortcutEntry(
            source: .custom(id),
            title: title,
            category: "Custom Hotkeys",
            combo: combo,
            isEnabled: enabled
        )
    }

    private func makeQuery() -> ShortcutQuery {
        let system = [
            systemEntry(64, title: "Show Spotlight search", category: "Spotlight", combo: sharedCombo, customized: true),
            systemEntry(32, title: "Mission Control", category: "Mission Control", enabled: false),
            systemEntry(500, title: "Mystery", category: "Other")
        ]
        let menus = [
            menuEntry(domain: PreferenceDomains.global, title: "Lock Screen", category: "All Applications", combo: hotkeyCombo),
            menuEntry(domain: "com.apple.Safari", title: "Show Web Inspector", category: "Safari", combo: sharedCombo)
        ]
        let custom = [
            customEntry(shellID, title: "Cleanup", combo: hotkeyCombo),
            customEntry(launchID, title: "Open Terminal", combo: KeyCombo(keyCode: UInt16(kVK_ANSI_O), modifiers: [.control])),
            customEntry(disabledShellID, title: "Old Script", combo: nil, enabled: false)
        ]
        let all = system + menus + custom
        let groups = ConflictDetector.detect(all)
        return ShortcutQuery(
            systemEntries: system,
            appMenuEntries: menus,
            customEntries: custom,
            conflictGroups: groups,
            conflictingIDs: Set(groups.flatMap { $0.entries.map(\.id) }),
            customActionKinds: [shellID: .shellScript, launchID: .launchApp, disabledShellID: .shellScript]
        )
    }

    func testBaseEntriesPerScope() {
        let query = makeQuery()
        XCTAssertEqual(query.baseEntries(for: .all).count, 8)
        XCTAssertEqual(query.baseEntries(for: .systemAll).count, 3)
        XCTAssertEqual(query.baseEntries(for: .systemCategory("Spotlight")).map(\.title), ["Show Spotlight search"])
        XCTAssertTrue(query.baseEntries(for: .systemCategory("Nope")).isEmpty)
        XCTAssertEqual(query.baseEntries(for: .appMenusAll).count, 2)
        XCTAssertEqual(query.baseEntries(for: .appMenuDomain("com.apple.Safari")).map(\.title), ["Show Web Inspector"])
        XCTAssertTrue(query.baseEntries(for: .appMenuDomain("com.example.none")).isEmpty)
        XCTAssertEqual(query.baseEntries(for: .custom).count, 3)
    }

    func testConflictsScopeContainsOnlyEntriesInConflictGroups() {
        let query = makeQuery()
        // Lock Screen (global menu) and Cleanup (custom) share hotkeyCombo; Spotlight + Safari share sharedCombo
        // (Spotlight is global, so the group is global and contains both).
        let ids = Set(query.baseEntries(for: .conflicts).map(\.title))
        XCTAssertEqual(ids, ["Lock Screen", "Cleanup", "Show Spotlight search", "Show Web Inspector"])
        XCTAssertEqual(query.conflictGroups.count, 2)
    }

    func testDisplayCategoryUsesActionKindLabelForCustomEntriesOnly() {
        let query = makeQuery()
        let shell = customEntry(shellID, title: "Cleanup", combo: hotkeyCombo)
        XCTAssertEqual(query.displayCategory(for: shell), HotkeyAction.Kind.shellScript.label)
        // Unknown custom id falls back to the entry's own category
        let orphan = customEntry(UUID(), title: "Orphan", combo: nil)
        XCTAssertEqual(query.displayCategory(for: orphan), "Custom Hotkeys")
        XCTAssertEqual(query.displayCategory(for: query.systemEntries[0]), "Spotlight")
    }

    func testAvailableCategoryItemsAreSortedCountedAndCarryMetadata() throws {
        let query = makeQuery()

        let custom = query.availableFilterCategoryItems(for: .custom)
        XCTAssertEqual(custom.map(\.name), ["Launch App", "Run Shell Script"])
        XCTAssertEqual(custom.map(\.count), [1, 2])
        XCTAssertTrue(custom.allSatisfy { $0.kind == .actionType })
        XCTAssertEqual(custom.map(\.systemImage), ["app.badge", "terminal"])

        let menus = query.availableFilterCategoryItems(for: .appMenusAll)
        XCTAssertEqual(menus.map(\.name), ["All Applications", "Safari"])
        XCTAssertEqual(menus.map(\.systemImage), ["globe", "app"])
        XCTAssertTrue(menus.allSatisfy { $0.kind == .application })

        let system = query.availableFilterCategoryItems(for: .all, sourceFilter: .system)
        XCTAssertEqual(system.map(\.name), ["Mission Control", "Other", "Spotlight"])
        XCTAssertTrue(system.allSatisfy { $0.kind == .systemGroup })
        XCTAssertEqual(try XCTUnwrap(system.first { $0.name == "Spotlight" }).systemImage, "magnifyingglass")
        XCTAssertEqual(try XCTUnwrap(system.first { $0.name == "Other" }).systemImage, "gearshape")

        let conflicts = query.availableFilterCategoryItems(for: .conflicts)
        XCTAssertEqual(Set(conflicts.map(\.name)), ["All Applications", "Run Shell Script", "Safari", "Spotlight"])
    }

    func testEmptyCriteriaReturnsBaseEntriesUnchanged() {
        let query = makeQuery()
        XCTAssertEqual(
            query.filteredEntries(scope: .all, criteria: ShortcutFilterCriteria(), layout: layout),
            query.baseEntries(for: .all)
        )
        XCTAssertEqual(
            query.filteredConflictGroups(criteria: ShortcutFilterCriteria(), layout: layout),
            query.conflictGroups
        )
        // Whitespace-only queries are still "empty"
        XCTAssertEqual(
            query.filteredEntries(scope: .custom, criteria: ShortcutFilterCriteria(query: "   "), layout: layout).count,
            3
        )
    }

    func testFacetsCombineWithStrictAND() {
        let query = makeQuery()
        func titles(_ criteria: ShortcutFilterCriteria, scope: ShortcutEntryScope = .all) -> [String] {
            query.filteredEntries(scope: scope, criteria: criteria, layout: layout).map(\.title)
        }

        XCTAssertEqual(titles(ShortcutFilterCriteria(sourceFilter: .system)).count, 3)
        XCTAssertEqual(titles(ShortcutFilterCriteria(enabledFilter: .disabled)), ["Mission Control", "Old Script"])
        XCTAssertFalse(titles(ShortcutFilterCriteria(modifiedOnly: true)).contains("Mystery"))
        XCTAssertFalse(titles(ShortcutFilterCriteria(modifiedOnly: true)).contains("Mission Control"))
        XCTAssertEqual(
            titles(ShortcutFilterCriteria(sourceFilter: .system, modifiedOnly: true)),
            ["Show Spotlight search"]
        )
        XCTAssertEqual(
            titles(ShortcutFilterCriteria(categoryFilter: HotkeyAction.Kind.shellScript.label, enabledFilter: .enabled)),
            ["Cleanup"]
        )
        XCTAssertEqual(
            titles(ShortcutFilterCriteria(sourceFilter: .appMenu, categoryFilter: "Safari")),
            ["Show Web Inspector"]
        )
        XCTAssertTrue(titles(ShortcutFilterCriteria(sourceFilter: .system, categoryFilter: "Safari")).isEmpty)
    }

    func testQueryMatchesActionKindLabelOfCustomEntriesAndComboFilter() {
        let query = makeQuery()
        func titles(_ criteria: ShortcutFilterCriteria) -> Set<String> {
            Set(query.filteredEntries(scope: .all, criteria: criteria, layout: layout).map(\.title))
        }
        // "shell" only appears in the derived action-kind label, not in titles / stored categories
        XCTAssertEqual(titles(ShortcutFilterCriteria(query: "shell")), ["Cleanup", "Old Script"])
        XCTAssertEqual(titles(ShortcutFilterCriteria(query: "spotlight")), ["Show Spotlight search"])
        XCTAssertEqual(titles(ShortcutFilterCriteria(comboFilter: hotkeyCombo)), ["Lock Screen", "Cleanup"])
        XCTAssertTrue(titles(ShortcutFilterCriteria(query: "shell", comboFilter: sharedCombo)).isEmpty)
    }

    func testFilteredConflictGroupsKeepGroupsWithAnyMatchingEntry() {
        let query = makeQuery()
        func count(_ criteria: ShortcutFilterCriteria) -> Int {
            query.filteredConflictGroups(criteria: criteria, layout: layout).count
        }
        XCTAssertEqual(count(ShortcutFilterCriteria(query: "cleanup")), 1)
        XCTAssertEqual(count(ShortcutFilterCriteria(sourceFilter: .system)), 1)
        XCTAssertEqual(count(ShortcutFilterCriteria(sourceFilter: .custom)), 1)
        XCTAssertEqual(count(ShortcutFilterCriteria(categoryFilter: "Safari")), 1)
        XCTAssertEqual(count(ShortcutFilterCriteria(query: "does-not-exist")), 0)
        XCTAssertEqual(count(ShortcutFilterCriteria(enabledFilter: .disabled)), 0)
    }

    func testCategoryPresentationMetadata() {
        XCTAssertEqual(CategoryPresentation.systemCategoryIcon("Mission Control"), "macwindow.on.rectangle")
        XCTAssertEqual(CategoryPresentation.systemCategoryIcon("Unknown"), "gearshape")
        XCTAssertEqual(CategoryPresentation.inferredMetadata(for: "Run Shell Script").kind, .actionType)
        XCTAssertEqual(CategoryPresentation.inferredMetadata(for: "All Applications").systemImage, "globe")
        XCTAssertEqual(CategoryPresentation.inferredMetadata(for: "Spotlight").kind, .systemGroup)
        XCTAssertEqual(CategoryPresentation.inferredMetadata(for: "Other").kind, .systemGroup)
        XCTAssertEqual(CategoryPresentation.inferredMetadata(for: "Uninstalled FooApp").systemImage, "tag")
        let unknownCustom = CategoryPresentation.metadata(
            for: .custom(UUID()),
            displayName: "x",
            customActionKind: nil
        )
        XCTAssertEqual(unknownCustom.systemImage, "bolt.fill")
    }
}
