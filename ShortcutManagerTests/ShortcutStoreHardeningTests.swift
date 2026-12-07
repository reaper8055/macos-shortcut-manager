import Carbon.HIToolbox
import XCTest
@testable import ShortcutManager

/// Suspends callers until released; lets tests hold a store operation open at a precise point.
@MainActor
private final class OperationGate {
    var isArmed = false
    private(set) var isWaiting = false
    private var continuation: CheckedContinuation<Void, Never>?

    func pass() async {
        guard isArmed else { return }
        isWaiting = true
        await withCheckedContinuation { continuation = $0 }
        isWaiting = false
    }

    func release() {
        isArmed = false
        continuation?.resume()
        continuation = nil
    }

    func waitUntilWaiting() async {
        for _ in 0..<2_000 where !isWaiting {
            await Task.yield()
        }
    }
}

@MainActor
final class ShortcutStoreHardeningTests: XCTestCase {
    private var tempDir: TemporaryDirectory!
    private var backend: InMemoryPreferencesBackend!
    private var storage: CustomHotkeyStorage!
    private var backupDir: URL!

    override func setUp() async throws {
        tempDir = try TemporaryDirectory(prefix: "ShortcutStoreHardeningTests")
        backend = InMemoryPreferencesBackend.seededBaseline()
        storage = CustomHotkeyStorage(fileURL: tempDir.appendingPathComponent("hotkeys.json"))
        backupDir = tempDir.appendingPathComponent("Backups", isDirectory: true)
    }

    override func tearDown() async throws {
        tempDir?.cleanup()
    }

    private func makeStore(activateSettings: @escaping @MainActor () async -> Bool = { true }) -> ShortcutStore {
        ShortcutStore.makeTestStore(
            in: tempDir.url,
            backend: backend,
            storage: storage,
            backupDirectory: backupDir,
            candidateDomains: { [] },
            activateSettings: activateSettings
        )
    }

    private func hotkey(_ name: String, combo: KeyCombo, value: String = "com.apple.Terminal") -> CustomHotkey {
        CustomHotkey(name: name, combo: combo, action: HotkeyAction(kind: .launchApp, value: value))
    }

    // MARK: Derived state

    func testRebuildDerivedStateKeepsLookupsAndConflictsInSyncWithCustomLoad() throws {
        let shared = KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .command])
        let a = hotkey("A", combo: shared)
        let b = hotkey("B", combo: shared, value: "com.apple.Finder")
        try storage.save([a, b])

        let store = makeStore()
        let revisionBefore = store.revision
        store.loadCustomHotkeys()

        XCTAssertGreaterThan(store.revision, revisionBefore)
        XCTAssertEqual(store.customHotkey(id: a.id)?.name, "A")
        XCTAssertEqual(store.customHotkey(id: b.id)?.name, "B")
        XCTAssertNil(store.customHotkey(id: UUID()))
        XCTAssertEqual(store.entry(id: ShortcutEntry.id(forCustom: a.id))?.title, "A")
        XCTAssertEqual(store.allEntries.count, store.customEntries.count + store.systemEntries.count + store.appMenuEntries.count)
        // Custom load alone must refresh conflicts (previously only reloadSystem/app menus did)
        XCTAssertEqual(store.conflictGroups.count, 1)
        XCTAssertEqual(
            store.conflictingIDs,
            [ShortcutEntry.id(forCustom: a.id), ShortcutEntry.id(forCustom: b.id)]
        )
        XCTAssertEqual(store.baseEntriesCount(for: .conflicts), 2)

        // Removing one side clears the conflict and the id lookup
        try store.deleteCustomHotkey(id: b.id)
        XCTAssertTrue(store.conflictGroups.isEmpty)
        XCTAssertTrue(store.conflictingIDs.isEmpty)
        XCTAssertNil(store.customHotkey(id: b.id))
        XCTAssertNil(store.entry(id: ShortcutEntry.id(forCustom: b.id)))
    }

    func testEntryLookupMatchesAllEntriesForEverySource() async throws {
        let store = makeStore()
        await store.reloadAll()
        try store.addCustomHotkey(hotkey("Lookup", combo: KeyCombo(keyCode: UInt16(kVK_ANSI_L), modifiers: [.control, .option])))
        XCTAssertFalse(store.allEntries.isEmpty)
        for entry in store.allEntries {
            XCTAssertEqual(store.entry(id: entry.id), entry)
        }
    }

    // MARK: reloadAll (bug 9)

    func testReloadAllLoadsCustomHotkeysAndConflictsConsistently() async throws {
        let shared = KeyCombo(keyCode: UInt16(kVK_ANSI_K), modifiers: [.control, .command])
        try storage.save([hotkey("A", combo: shared), hotkey("B", combo: shared, value: "com.apple.Finder")])

        let store = makeStore()
        await store.reloadAll()

        XCTAssertEqual(store.customHotkeys.count, 2)
        XCTAssertEqual(store.conflictGroups.count, 1)
        XCTAssertEqual(store.conflictingIDs.count, 2)
        XCTAssertFalse(store.isLoadingAppMenus)
        XCTAssertNotNil(store.entry(id: "system.79"))
    }

    func testReloadAllIsSerializedBehindQueuedStoreOperations() async throws {
        try storage.save([hotkey("Queued", combo: KeyCombo(keyCode: UInt16(kVK_ANSI_Q), modifiers: [.control, .command]))])
        let store = makeStore()
        let gate = OperationGate()
        gate.isArmed = true

        let blocker = Task { @MainActor in
            try await store.enqueueStoreOperation { await gate.pass() }
        }
        await gate.waitUntilWaiting()
        XCTAssertTrue(gate.isWaiting)

        let reload = Task { @MainActor in await store.reloadAll() }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertTrue(store.customHotkeys.isEmpty, "reloadAll must wait for the queued operation instead of bypassing the queue")

        gate.release()
        try await blocker.value
        await reload.value
        XCTAssertEqual(store.customHotkeys.count, 1)
    }

    func testReloadAllCanBeCalledRepeatedlyWithoutDeadlock() async {
        let store = makeStore()
        await store.reloadAll()
        await store.reloadAll()
        async let first: Void = store.reloadAll()
        async let second: Void = store.reloadAll()
        _ = await (first, second)
        XCTAssertFalse(store.isLoadingAppMenus)
    }

    // MARK: mutateCustomHotkeys (bug 10)

    func testFailedUpdateOfUnknownHotkeyCreatesNoOrphanBackup() async throws {
        let store = makeStore()
        await store.reloadAll()
        XCTAssertTrue(store.backups.isEmpty)
        XCTAssertTrue(store.backupManager.listEntries().isEmpty)

        let ghost = hotkey("Ghost", combo: KeyCombo(keyCode: UInt16(kVK_ANSI_G), modifiers: [.control, .command]))
        XCTAssertThrowsMatching(
            try store.updateCustomHotkey(ghost),
            as: ShortcutStoreError.self,
            "customHotkeyNotFound"
        ) { $0 == .customHotkeyNotFound(ghost.id) }

        XCTAssertTrue(store.backups.isEmpty)
        XCTAssertTrue(store.backupManager.listEntries().isEmpty, "a failed mutation must not leave a baseline backup behind")
        XCTAssertTrue(store.customHotkeys.isEmpty)

        // A successful mutation still creates the safety backup
        try store.addCustomHotkey(ghost)
        XCTAssertFalse(store.backupManager.listEntries().isEmpty)
    }

    // MARK: Exclusive operation guard (11)

    private func assertMutatorsThrowOperationInProgress(
        _ store: ShortcutStore,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let combo = KeyCombo(keyCode: UInt16(kVK_ANSI_E), modifiers: [.control, .command])
        let candidate = hotkey("Blocked", combo: combo)
        func expectBlocked(_ name: String, _ body: () throws -> Void) {
            XCTAssertThrowsMatching(try body(), as: ShortcutStoreError.self, name, file: file, line: line) {
                $0 == .operationInProgress
            }
        }
        expectBlocked("setSystemShortcut") { try store.setSystemShortcut(id: 79, combo: combo, enabled: true) }
        expectBlocked("setSystemEnabled") { try store.setSystemEnabled(id: 79, enabled: false) }
        expectBlocked("resetSystemShortcut") { try store.resetSystemShortcut(id: 79) }
        expectBlocked("addCustomHotkey") { try store.addCustomHotkey(candidate) }
        expectBlocked("updateCustomHotkey") { try store.updateCustomHotkey(candidate) }
        expectBlocked("deleteCustomHotkey") { try store.deleteCustomHotkey(id: candidate.id) }
        expectBlocked("upsertCustomHotkeys") { try store.upsertCustomHotkeys([candidate]) }
    }

    func testOperationInProgressErrorHasReadableDescription() {
        XCTAssertEqual(ShortcutStoreError.operationInProgress.errorDescription, "A restore or import is in progress.")
        XCTAssertNotNil(ShortcutStoreError.operationInProgress.recoverySuggestion)
    }

    func testRestoreBlocksSynchronousMutatorsUntilFinished() async throws {
        let gate = OperationGate()
        let store = makeStore(activateSettings: {
            await gate.pass()
            return true
        })
        await store.reloadAll()
        try store.setSystemEnabled(id: 79, enabled: false)
        let baseline = try XCTUnwrap(store.backups.last)
        XCTAssertFalse(store.isExclusiveOperationInProgress)
        await store.applySystemChangesAndWait() // drain the apply task started by setSystemEnabled before arming the gate

        gate.isArmed = true
        let restore = Task { @MainActor in try await store.restore(baseline) }
        await gate.waitUntilWaiting()
        XCTAssertTrue(gate.isWaiting)
        XCTAssertTrue(store.isExclusiveOperationInProgress)
        XCTAssertTrue(store.isBackupOperationInProgress)

        assertMutatorsThrowOperationInProgress(store)

        gate.release()
        try await restore.value
        XCTAssertFalse(store.isExclusiveOperationInProgress)
        XCTAssertFalse(store.isBackupOperationInProgress)
        XCTAssertEqual(store.entry(id: "system.79")?.isEnabled, true)

        // Mutators work again afterwards
        try store.addCustomHotkey(hotkey("After", combo: KeyCombo(keyCode: UInt16(kVK_ANSI_A), modifiers: [.control, .command])))
        XCTAssertEqual(store.customHotkeys.count, 1)
    }

    func testApplyImportBlocksSynchronousMutatorsUntilFinished() async throws {
        let gate = OperationGate()
        let store = makeStore(activateSettings: {
            await gate.pass()
            return true
        })
        await store.reloadAll()
        let profile = store.makeProfile(includeSystem: true, includeAppMenus: false, includeCustom: false)
        try store.setSystemEnabled(id: 79, enabled: false)
        XCTAssertEqual(store.entry(id: "system.79")?.isEnabled, false)
        await store.applySystemChangesAndWait() // drain the apply task started by setSystemEnabled before arming the gate

        gate.isArmed = true
        let importTask = Task { @MainActor in try await store.applyImport(profile) }
        await gate.waitUntilWaiting()
        XCTAssertTrue(store.isExclusiveOperationInProgress)
        XCTAssertFalse(store.isBackupOperationInProgress)

        assertMutatorsThrowOperationInProgress(store)

        gate.release()
        try await importTask.value
        XCTAssertFalse(store.isExclusiveOperationInProgress)
        XCTAssertEqual(store.entry(id: "system.79")?.isEnabled, true)
        try store.setSystemEnabled(id: 79, enabled: false)
    }

    func testFailedRestoreAlsoClearsExclusiveFlag() async throws {
        let store = makeStore()
        await store.reloadAll()
        let missing = Backup(
            url: backupDir.appendingPathComponent("missing-backup", isDirectory: true),
            createdAt: Date(),
            reason: "gone",
            kind: .manual
        )
        do {
            try await store.restore(missing)
            XCTFail("Expected restore of a missing backup to throw")
        } catch {}
        XCTAssertFalse(store.isExclusiveOperationInProgress)
        XCTAssertFalse(store.isBackupOperationInProgress)
    }
}
