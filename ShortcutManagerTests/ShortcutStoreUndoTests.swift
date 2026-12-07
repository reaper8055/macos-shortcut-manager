import Carbon.HIToolbox
import Foundation
import XCTest
@testable import ShortcutManager

@MainActor
final class ShortcutStoreUndoTests: XCTestCase {
    private var tempDir: TemporaryDirectory!
    private var backend: InMemoryPreferencesBackend!
    private var undoManager: UndoManager!

    override func setUp() async throws {
        tempDir = try TemporaryDirectory(prefix: "ShortcutStoreUndoTests")
        backend = InMemoryPreferencesBackend.seededBaseline()
        undoManager = UndoManager()
        undoManager.groupsByEvent = false
    }

    override func tearDown() async throws {
        undoManager = nil
        backend = nil
        tempDir?.cleanup()
        tempDir = nil
    }

    private func makeStore(
        candidateDomains: @escaping @Sendable () -> [String] = { ["com.apple.Safari"] }
    ) async -> ShortcutStore {
        let store = ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: backend,
            candidateDomains: candidateDomains
        )
        store.undoManager = undoManager
        await store.reloadAll()
        return store
    }

    // MARK: - System shortcuts

    func testSystemShortcutToggleRebindClearAndResetUndoRedo() async throws {
        let store = await makeStore()

        // 1. Toggle an uncustomized system shortcut (#64 Spotlight) -> Undo restores uncustomized default -> Redo reapplies
        let spotID = ShortcutEntry.id(forSystem: 64)
        let spotBefore = try XCTUnwrap(store.entry(id: spotID))
        XCTAssertFalse(spotBefore.isCustomized)
        let initialEnabled = spotBefore.isEnabled

        try store.setSystemEnabled(id: 64, enabled: !initialEnabled)
        XCTAssertTrue(undoManager.canUndo)
        XCTAssertEqual(undoManager.undoActionName, initialEnabled ? "Disable Shortcut" : "Enable Shortcut")
        XCTAssertEqual(store.entry(id: spotID)?.isEnabled, !initialEnabled)
        XCTAssertEqual(store.entry(id: spotID)?.isCustomized, true)

        undoManager.undo()
        XCTAssertTrue(undoManager.canRedo)
        XCTAssertEqual(undoManager.redoActionName, initialEnabled ? "Disable Shortcut" : "Enable Shortcut")
        XCTAssertEqual(store.entry(id: spotID)?.isEnabled, initialEnabled)
        XCTAssertEqual(store.entry(id: spotID)?.isCustomized, false)

        undoManager.redo()
        XCTAssertTrue(undoManager.canUndo)
        XCTAssertEqual(store.entry(id: spotID)?.isEnabled, !initialEnabled)
        XCTAssertEqual(store.entry(id: spotID)?.isCustomized, true)

        // 2. Rebind customized system shortcut (#79) -> Undo restores prior combo -> Redo reapplies new combo
        let sys79ID = ShortcutEntry.id(forSystem: 79)
        let original79 = try XCTUnwrap(store.entry(id: sys79ID))
        XCTAssertTrue(original79.isCustomized)
        let reboundCombo = KeyCombo(keyCode: UInt16(kVK_F11), modifiers: [.option])

        try store.setSystemShortcut(id: 79, combo: reboundCombo, enabled: true)
        XCTAssertEqual(undoManager.undoActionName, "Change Shortcut")
        XCTAssertEqual(store.entry(id: sys79ID)?.combo, reboundCombo)

        undoManager.undo()
        XCTAssertEqual(undoManager.redoActionName, "Change Shortcut")
        XCTAssertEqual(store.entry(id: sys79ID)?.combo, original79.combo)
        XCTAssertEqual(store.entry(id: sys79ID)?.isCustomized, true)

        undoManager.redo()
        XCTAssertEqual(store.entry(id: sys79ID)?.combo, reboundCombo)

        // 3. Clear system shortcut (#79 -> nil) -> Undo restores rebound combo -> Redo clears again
        try store.setSystemShortcut(id: 79, combo: nil, enabled: true)
        XCTAssertEqual(undoManager.undoActionName, "Clear Shortcut")
        XCTAssertNil(store.entry(id: sys79ID)?.combo)

        undoManager.undo()
        XCTAssertEqual(undoManager.redoActionName, "Clear Shortcut")
        XCTAssertEqual(store.entry(id: sys79ID)?.combo, reboundCombo)

        undoManager.redo()
        XCTAssertNil(store.entry(id: sys79ID)?.combo)

        // 4. Reset customized system shortcut to macOS default -> Undo restores cleared customized state -> Redo resets
        try store.resetSystemShortcut(id: 79)
        XCTAssertEqual(undoManager.undoActionName, "Reset Shortcut")
        XCTAssertEqual(store.entry(id: sys79ID)?.isCustomized, false)
        XCTAssertEqual(store.entry(id: sys79ID)?.combo, original79.defaultCombo)

        undoManager.undo()
        XCTAssertEqual(undoManager.redoActionName, "Reset Shortcut")
        XCTAssertEqual(store.entry(id: sys79ID)?.isCustomized, true)
        XCTAssertNil(store.entry(id: sys79ID)?.combo)

        undoManager.redo()
        XCTAssertEqual(store.entry(id: sys79ID)?.isCustomized, false)
        XCTAssertEqual(store.entry(id: sys79ID)?.combo, original79.defaultCombo)
    }

    // MARK: - Custom hotkeys

    func testCustomHotkeyAddEditInstantActionsAndDeleteUndoRedo() async throws {
        let store = await makeStore()
        let comboA = KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.control, .option])
        let comboB = KeyCombo(keyCode: UInt16(kVK_ANSI_B), modifiers: [.control, .option])
        let hkA = CustomHotkey(name: "First", combo: comboA, action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder"))
        let hkB = CustomHotkey(name: "Second", combo: comboB, action: HotkeyAction(kind: .openURL, value: "https://example.com"))
        let hkC = CustomHotkey(name: "Third", combo: nil, action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal"))

        // Add -> Undo -> Redo
        try store.addCustomHotkey(hkA)
        XCTAssertEqual(undoManager.undoActionName, "Add Custom Hotkey")
        XCTAssertNotNil(store.customHotkey(id: hkA.id))

        undoManager.undo()
        XCTAssertNil(store.customHotkey(id: hkA.id))
        XCTAssertTrue(undoManager.canRedo)
        XCTAssertEqual(undoManager.redoActionName, "Add Custom Hotkey")

        undoManager.redo()
        XCTAssertEqual(store.customHotkey(id: hkA.id)?.name, "First")

        try store.addCustomHotkey(hkB)
        try store.addCustomHotkey(hkC)

        // Edit with default action name -> Undo -> Redo
        var editedB = hkB
        editedB.name = "Second Renamed"
        try store.updateCustomHotkey(editedB)
        XCTAssertEqual(undoManager.undoActionName, "Edit Custom Hotkey")
        XCTAssertEqual(store.customHotkey(id: hkB.id)?.name, "Second Renamed")

        undoManager.undo()
        XCTAssertEqual(store.customHotkey(id: hkB.id)?.name, "Second")
        XCTAssertEqual(undoManager.redoActionName, "Edit Custom Hotkey")

        undoManager.redo()
        XCTAssertEqual(store.customHotkey(id: hkB.id)?.name, "Second Renamed")

        // Instant toggle + instant rebind action names
        var disabledB = try XCTUnwrap(store.customHotkey(id: hkB.id))
        disabledB.isEnabled = false
        try store.updateCustomHotkey(disabledB, actionName: "Disable Hotkey")
        XCTAssertEqual(undoManager.undoActionName, "Disable Hotkey")
        XCTAssertEqual(store.customHotkey(id: hkB.id)?.isEnabled, false)

        undoManager.undo()
        XCTAssertEqual(store.customHotkey(id: hkB.id)?.isEnabled, true)
        undoManager.redo()
        XCTAssertEqual(store.customHotkey(id: hkB.id)?.isEnabled, false)

        var reboundB = try XCTUnwrap(store.customHotkey(id: hkB.id))
        let comboR = KeyCombo(keyCode: UInt16(kVK_ANSI_R), modifiers: [.control, .option])
        reboundB.combo = comboR
        try store.updateCustomHotkey(reboundB, actionName: "Change Shortcut")
        XCTAssertEqual(undoManager.undoActionName, "Change Shortcut")
        XCTAssertEqual(store.customHotkey(id: hkB.id)?.combo, comboR)

        undoManager.undo()
        XCTAssertEqual(store.customHotkey(id: hkB.id)?.combo, comboB)
        undoManager.redo()
        XCTAssertEqual(store.customHotkey(id: hkB.id)?.combo, comboR)

        // Delete middle item preserves original index on Undo and removes again on Redo
        try store.deleteCustomHotkey(id: hkB.id)
        XCTAssertEqual(undoManager.undoActionName, "Delete Custom Hotkey")
        XCTAssertEqual(store.customHotkeys.map(\.id), [hkA.id, hkC.id])

        undoManager.undo()
        XCTAssertEqual(undoManager.redoActionName, "Delete Custom Hotkey")
        XCTAssertEqual(store.customHotkeys.map(\.id), [hkA.id, hkB.id, hkC.id])

        undoManager.redo()
        XCTAssertEqual(store.customHotkeys.map(\.id), [hkA.id, hkC.id])
    }

    func testDeleteThenUndoPreservesUnreviewedImportedScriptGuard() async throws {
        let store = await makeStore()
        let guarded = CustomHotkey(
            name: "Imported Shell Script",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_S), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .shellScript, value: "echo guarded"),
            isEnabled: false
        )
        try store.addCustomHotkey(guarded)
        store.recordImportedGuardedHotkeys([guarded.id])
        undoManager.removeAllActions()

        XCTAssertTrue(store.unreviewedImportedHotkeyIDs.contains(guarded.id))

        // Delete -> Undo must keep the hotkey in unreviewedImportedHotkeyIDs (never bypass Script Guard)
        try store.deleteCustomHotkey(id: guarded.id)
        XCTAssertEqual(undoManager.undoActionName, "Delete Custom Hotkey")
        XCTAssertNil(store.customHotkey(id: guarded.id))
        XCTAssertFalse(store.unreviewedImportedHotkeyIDs.contains(guarded.id))

        undoManager.undo()
        XCTAssertEqual(store.customHotkey(id: guarded.id)?.isEnabled, false)
        XCTAssertTrue(
            store.unreviewedImportedHotkeyIDs.contains(guarded.id),
            "Delete -> Undo must restore unreviewedImportedHotkeyIDs so Script Guard cannot be bypassed"
        )

        undoManager.redo()
        XCTAssertNil(store.customHotkey(id: guarded.id))
        XCTAssertFalse(store.unreviewedImportedHotkeyIDs.contains(guarded.id))

        undoManager.undo()
        XCTAssertTrue(store.unreviewedImportedHotkeyIDs.contains(guarded.id))

        // Enabling + marking reviewed -> Undo restores disabled state AND unreviewed guard flag
        var enabled = try XCTUnwrap(store.customHotkey(id: guarded.id))
        enabled.isEnabled = true
        try store.updateCustomHotkey(enabled, actionName: "Enable Hotkey")
        store.markImportedHotkeyReviewed(guarded.id)
        XCTAssertFalse(store.unreviewedImportedHotkeyIDs.contains(guarded.id))

        undoManager.undo()
        XCTAssertEqual(store.customHotkey(id: guarded.id)?.isEnabled, false)
        XCTAssertTrue(store.unreviewedImportedHotkeyIDs.contains(guarded.id))
    }

    // MARK: - App menu shortcuts (async undo/redo)

    func testAppMenuAddRenameAndDeleteUndoRedo() async throws {
        let store = await makeStore()
        let domain = "com.apple.Safari"
        let combo1 = KeyCombo(keyCode: UInt16(kVK_ANSI_E), modifiers: [.command, .shift])
        let combo2 = KeyCombo(keyCode: UInt16(kVK_ANSI_P), modifiers: [.command, .option])

        // 1. Add
        try await store.setAppMenuShortcut(domain: domain, menuTitle: "Export", combo: combo1)
        XCTAssertTrue(undoManager.canUndo)
        XCTAssertEqual(undoManager.undoActionName, "Add App Menu Shortcut")
        XCTAssertEqual(store.entry(id: ShortcutEntry.id(forAppMenu: domain, title: "Export"))?.combo, combo1)

        undoManager.undo()
        XCTAssertTrue(undoManager.canRedo, "Redo stack must be populated synchronously during undo()")
        XCTAssertFalse(undoManager.canUndo)
        XCTAssertEqual(undoManager.redoActionName, "Add App Menu Shortcut")
        await store.waitForPendingOperations()
        XCTAssertNil(store.entry(id: ShortcutEntry.id(forAppMenu: domain, title: "Export")))

        undoManager.redo()
        XCTAssertTrue(undoManager.canUndo, "Undo stack must be repopulated synchronously during redo()")
        XCTAssertFalse(undoManager.canRedo)
        XCTAssertEqual(undoManager.undoActionName, "Add App Menu Shortcut")
        await store.waitForPendingOperations()
        XCTAssertEqual(store.entry(id: ShortcutEntry.id(forAppMenu: domain, title: "Export"))?.combo, combo1)

        // 2. Rename + rebind
        try await store.setAppMenuShortcut(
            domain: domain,
            menuTitle: "Export PDF",
            combo: combo2,
            replacing: "Export"
        )
        XCTAssertEqual(undoManager.undoActionName, "Edit App Menu Shortcut")
        XCTAssertNil(store.entry(id: ShortcutEntry.id(forAppMenu: domain, title: "Export")))
        XCTAssertEqual(store.entry(id: ShortcutEntry.id(forAppMenu: domain, title: "Export PDF"))?.combo, combo2)

        undoManager.undo()
        XCTAssertTrue(undoManager.canRedo)
        XCTAssertEqual(undoManager.redoActionName, "Edit App Menu Shortcut")
        await store.waitForPendingOperations()
        XCTAssertEqual(store.entry(id: ShortcutEntry.id(forAppMenu: domain, title: "Export"))?.combo, combo1)
        XCTAssertNil(store.entry(id: ShortcutEntry.id(forAppMenu: domain, title: "Export PDF")))

        undoManager.redo()
        XCTAssertTrue(undoManager.canUndo)
        await store.waitForPendingOperations()
        XCTAssertNil(store.entry(id: ShortcutEntry.id(forAppMenu: domain, title: "Export")))
        XCTAssertEqual(store.entry(id: ShortcutEntry.id(forAppMenu: domain, title: "Export PDF"))?.combo, combo2)

        // 3. Delete
        try await store.removeAppMenuShortcut(domain: domain, menuTitle: "Export PDF")
        XCTAssertEqual(undoManager.undoActionName, "Delete App Menu Shortcut")
        XCTAssertNil(store.entry(id: ShortcutEntry.id(forAppMenu: domain, title: "Export PDF")))

        undoManager.undo()
        XCTAssertTrue(undoManager.canRedo)
        XCTAssertEqual(undoManager.redoActionName, "Delete App Menu Shortcut")
        await store.waitForPendingOperations()
        XCTAssertEqual(store.entry(id: ShortcutEntry.id(forAppMenu: domain, title: "Export PDF"))?.combo, combo2)

        undoManager.redo()
        XCTAssertTrue(undoManager.canUndo)
        await store.waitForPendingOperations()
        XCTAssertNil(store.entry(id: ShortcutEntry.id(forAppMenu: domain, title: "Export PDF")))
    }

    // MARK: - Bulk operations clear undo stack

    func testRestoreAndApplyImportClearUndoStack() async throws {
        let store = await makeStore()

        // Create a baseline backup and perform a mutation so undo stack is non-empty
        try await store.createBackup(reason: "Pre-edit baseline")
        let baseline = try XCTUnwrap(store.backups.first)
        try store.setSystemEnabled(id: 79, enabled: false)
        XCTAssertTrue(undoManager.canUndo)

        // Failed restore must NOT wipe undo stack
        let missing = Backup(
            url: tempDir.appendingPathComponent("missing-backup", isDirectory: true),
            createdAt: Date(),
            reason: "Missing",
            kind: .manual
        )
        do {
            try await store.restore(missing)
            XCTFail("Expected restore of missing backup to throw")
        } catch {}
        XCTAssertTrue(undoManager.canUndo, "Failed restore must not clear undo stack")

        // Committed restore MUST clear undo stack
        try await store.restore(baseline)
        XCTAssertFalse(undoManager.canUndo, "Committed restore must clear undo stack")
        XCTAssertFalse(undoManager.canRedo)

        // Perform another mutation so undo stack is non-empty, then commit applyImport
        try store.setSystemEnabled(id: 79, enabled: false)
        XCTAssertTrue(undoManager.canUndo)

        let importedHotkey = CustomHotkey(
            name: "Imported App Launcher",
            combo: KeyCombo(keyCode: UInt16(kVK_ANSI_I), modifiers: [.control, .option]),
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Finder"),
            isEnabled: true
        )
        let profile = ShortcutProfile(custom: [importedHotkey])
        try await store.applyImport(profile, sourceName: "test.json")
        XCTAssertFalse(undoManager.canUndo, "Committed profile import must clear undo stack")
        XCTAssertFalse(undoManager.canRedo)
    }

    func testExplicitUndoManagerParameterOverridesStoreDefault() async throws {
        let store = await makeStore()
        let overrideUndo = UndoManager()
        overrideUndo.groupsByEvent = false

        try store.setSystemEnabled(id: 79, enabled: false, undoManager: overrideUndo)
        XCTAssertFalse(undoManager.canUndo)
        XCTAssertTrue(overrideUndo.canUndo)
        XCTAssertEqual(overrideUndo.undoActionName, "Disable Shortcut")

        overrideUndo.undo()
        XCTAssertEqual(store.entry(id: ShortcutEntry.id(forSystem: 79))?.isEnabled, true)
        XCTAssertTrue(overrideUndo.canRedo)
    }
}
