import AppKit
import Observation
import os

/// Single source of truth for the UI: aggregates all providers, tracks conflicts, performs writes.
@MainActor
@Observable
final class ShortcutStore {
    // MARK: State

    private(set) var systemEntries: [ShortcutEntry] = []
    private(set) var appMenuEntries: [ShortcutEntry] = []
    private(set) var customHotkeys: [CustomHotkey] = []
    // Derived caches: only ever written by `rebuildDerivedState()`.
    private(set) var customEntries: [ShortcutEntry] = []
    private(set) var allEntries: [ShortcutEntry] = []
    private(set) var entriesByID: [String: ShortcutEntry] = [:]
    private(set) var customHotkeysByID: [UUID: CustomHotkey] = [:]
    private(set) var conflictGroups: [ConflictGroup] = []
    private(set) var conflictingIDs: Set<String> = []
    private var query = ShortcutQuery.empty
    private(set) var hotkeyErrors: [UUID: String] = [:]
    private(set) var installedApps: [AppInfo] = []
    private(set) var backups: [Backup] = []
    private(set) var corruptedBackups: [CorruptedBackup] = []
    private(set) var isBackupOperationInProgress = false
    /// True while a restore or profile import is rewriting state; synchronous mutators throw `.operationInProgress`.
    private(set) var isExclusiveOperationInProgress = false
    private(set) var isLoadingAppMenus = false
    private(set) var customStorageCorrupted = false
    private(set) var revision: Int = 0
    var lastImportWarnings: [String] = []
    private var importReview = ImportReviewState()
    var lastImportSummary: ImportSummary? {
        get { importReview.summary }
        set { importReview.summary = newValue }
    }

    var unreviewedImportedHotkeyIDs: Set<UUID> { importReview.unreviewedIDs }

    /// Shown in a non-modal dismissible banner for unprompted/background failures (startup load, async system apply).
    var backgroundError: PresentableError?
    /// Set when activateSettings failed: changes apply after logout.
    var needsLogout = false
    /// Last result of "Test action" / hotkey run.
    var lastActionFeedback: ActionFeedback?

    var customHotkeysPaused: Bool {
        didSet {
            userDefaults.set(customHotkeysPaused, forKey: AppSettingsKey.customHotkeysPaused)
            registerHotkeys()
        }
    }

    /// While any shortcut recorder is active, custom hotkeys are suspended so they can be re-recorded.
    private(set) var activeRecorderID: UUID?
    var isRecording = false {
        didSet {
            if !isRecording { activeRecorderID = nil }
            if oldValue != isRecording { registerHotkeys() }
        }
    }

    func beginRecording(_ id: UUID) {
        activeRecorderID = id
        if !isRecording { isRecording = true }
    }

    func endRecording(_ id: UUID) {
        guard activeRecorderID == id else { return }
        activeRecorderID = nil
        if isRecording { isRecording = false }
    }

    /// Main-actor-isolated weak holder so `@MainActor @Sendable` store operations can reference an `UndoManager`.
    @MainActor
    final class UndoManagerRef {
        weak var value: UndoManager?
        init(_ value: UndoManager?) { self.value = value }
    }

    /// Window undo manager wired from `MainView`; individual mutations may override via their `undoManager:` parameter.
    @ObservationIgnored weak var undoManager: UndoManager?

    // MARK: Dependencies

    let backend: PreferencesBackend
    let symbolic: SymbolicHotKeysProvider
    let appMenus: AppMenuShortcutsProvider
    let storage: CustomHotkeyStorage
    let backupManager: BackupManager
    private let liveHotkeys: Bool
    private let hotKeyRegistry: any HotKeyRegistering
    private let userDefaults: UserDefaults
    private let activateSettings: @MainActor () async -> Bool
    private var onShutdown: (@MainActor () -> Void)?
    private let registeredTokenBox = OSAllocatedUnfairLock<[UInt32]>(initialState: [])
    private(set) var isShutDown = false
    private var customStorageErrorDetail: String?
    private var startupTasks: [Task<Void, Never>] = []
    private var storeOperationTask: Task<Void, Never>?
    private var systemApplyGeneration: UInt64 = 0
    private var systemApplyTask: Task<Void, Never>?

    deinit {
        let tokens = registeredTokenBox.withLock { tokens -> [UInt32] in
            let copy = tokens
            tokens.removeAll()
            return copy
        }
        if !tokens.isEmpty {
            let registry = hotKeyRegistry
            Task { @MainActor in
                tokens.forEach(registry.unregister)
            }
        }
    }

    init(backend: PreferencesBackend = CFPreferencesBackend.shared,
         storage: CustomHotkeyStorage = .default,
         backupDirectory: URL = BackupManager.defaultDirectory,
         candidateDomains: @escaping @Sendable () -> [String] = AppMenuShortcutsProvider.defaultCandidateDomains,
         liveHotkeys: Bool = true,
         hotKeyRegistry: (any HotKeyRegistering)? = nil,
         userDefaults: UserDefaults = .standard,
         activateSettings: @escaping @MainActor () async -> Bool = { await SettingsActivator.activate() },
         onShutdown: (@MainActor () -> Void)? = nil) {
        self.backend = backend
        self.symbolic = SymbolicHotKeysProvider(backend: backend)
        self.appMenus = AppMenuShortcutsProvider(backend: backend, candidateDomains: candidateDomains)
        self.storage = storage
        self.backupManager = BackupManager(
            directory: backupDirectory,
            symbolic: symbolic,
            appMenus: appMenus,
            customStorage: storage
        )
        self.liveHotkeys = liveHotkeys
        self.hotKeyRegistry = hotKeyRegistry ?? (liveHotkeys ? HotKeyCenter.shared : NoOpHotKeyRegistry())
        self.userDefaults = userDefaults
        self.customHotkeysPaused = userDefaults.bool(forKey: AppSettingsKey.customHotkeysPaused)
        self.activateSettings = activateSettings
        self.onShutdown = onShutdown
    }

    // MARK: Derived

    /// Rebuilds every cached view of the catalogue (`allEntries`, `customEntries`, id lookups, conflicts,
    /// the `ShortcutQuery` read model) from `systemEntries` / `appMenuEntries` / `customHotkeys` and bumps `revision`.
    /// Every mutation of those three inputs must be followed by exactly this call.
    private func rebuildDerivedState() {
        let custom = customHotkeys.map { $0.makeShortcutEntry() }
        let all = systemEntries + appMenuEntries + custom
        let groups = ConflictDetector.detect(all)

        customEntries = custom
        allEntries = all
        entriesByID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        customHotkeysByID = Dictionary(customHotkeys.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        conflictGroups = groups
        conflictingIDs = Set(groups.flatMap { $0.entries.map(\.id) })
        query = ShortcutQuery(
            systemEntries: systemEntries,
            appMenuEntries: appMenuEntries,
            customEntries: custom,
            conflictGroups: groups,
            conflictingIDs: conflictingIDs,
            customActionKinds: customHotkeysByID.mapValues(\.action.kind),
            allEntries: all
        )
        revision &+= 1
    }

    var systemCategories: [String] {
        Array(Set(systemEntries.map(\.category))).sorted()
    }

    var appMenuDomains: [(domain: String, name: String)] {
        var seen: [String: String] = [:]
        for e in appMenuEntries { if case .appMenu(let d, _) = e.source { seen[d] = e.category } }
        return seen.map { ($0.key, $0.value) }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func entry(id: String) -> ShortcutEntry? { entriesByID[id] }

    func customHotkey(id: UUID) -> CustomHotkey? { customHotkeysByID[id] }

    typealias EntryScope = ShortcutEntryScope

    /// Display category shown in tables and category filter menus (action kind label for custom hotkeys).
    func displayCategory(for entry: ShortcutEntry) -> String {
        query.displayCategory(for: entry)
    }

    func baseEntriesCount(for scope: EntryScope) -> Int {
        query.baseEntries(for: scope).count
    }

    /// Available metadata-enriched category options for `scope` narrowed by `sourceFilter`.
    func availableFilterCategoryItems(
        for scope: EntryScope,
        sourceFilter: ShortcutSourceFilter = .all
    ) -> [FilterCategoryItem] {
        query.availableFilterCategoryItems(for: scope, sourceFilter: sourceFilter)
    }

    func filteredEntries(
        scope: EntryScope = .all,
        criteria: ShortcutFilterCriteria,
        layout: KeyboardLayout = .shared
    ) -> [ShortcutEntry] {
        query.filteredEntries(scope: scope, criteria: criteria, layout: layout)
    }

    func filteredConflictGroups(
        criteria: ShortcutFilterCriteria,
        layout: KeyboardLayout = .shared
    ) -> [ConflictGroup] {
        query.filteredConflictGroups(criteria: criteria, layout: layout)
    }

    func conflicts(for combo: KeyCombo, scope: String?, excluding id: String?) -> [ShortcutEntry] {
        ConflictDetector.conflicts(for: combo, scope: scope, excluding: id, in: allEntries)
    }

    /// Bundle URL of the installed application an entry belongs to or launches, if any.
    func applicationURL(for entry: ShortcutEntry) -> URL? {
        let bundleID: String
        switch entry.source {
        case .appMenu(let domain, _):
            guard domain != PreferenceDomains.global else { return nil }
            bundleID = domain
        case .custom(let uuid):
            guard let hotkey = customHotkey(id: uuid), hotkey.action.kind == .launchApp else { return nil }
            bundleID = hotkey.action.value.trimmingCharacters(in: .whitespacesAndNewlines)
        case .system:
            return nil
        }
        guard !bundleID.isEmpty else { return nil }
        return installedApps.first(where: { $0.bundleID == bundleID })?.url
            ?? InstalledApps.applicationURL(for: bundleID)
    }

    /// Awaits any currently queued asynchronous store operation (such as app-menu undo/redo snapshots).
    func waitForPendingOperations() async {
        await storeOperationTask?.value
    }

    /// Tears down active tasks, unregisters Carbon hotkeys, and invokes optional teardown hooks.
    func shutdown() {
        isShutDown = true
        cancelStartupTasks()
        systemApplyTask?.cancel()
        systemApplyTask = nil
        storeOperationTask?.cancel()
        storeOperationTask = nil
        unregisterHotkeys()
        let shutdownHandler = onShutdown
        onShutdown = nil
        shutdownHandler?()
    }

    private func cancelStartupTasks() {
        for task in startupTasks { task.cancel() }
        startupTasks.removeAll()
    }

    private func unregisterHotkeys() {
        let tokens = registeredTokenBox.withLock { tokens -> [UInt32] in
            let copy = tokens
            tokens.removeAll()
            return copy
        }
        guard !tokens.isEmpty else { return }
        tokens.forEach(hotKeyRegistry.unregister)
    }

    // MARK: Loading

    func start() {
        isShutDown = false
        cancelStartupTasks()
        loadCustomHotkeys()
        reloadSystem()
        registerHotkeys()
        refreshBackups()
        startupTasks = [
            Task { [weak self] in
                guard let self, !self.isShutDown, !Task.isCancelled else { return }
                await self.reloadAppMenus()
            },
            Task { [weak self] in
                guard let self, !self.isShutDown, !Task.isCancelled else { return }
                await self.refreshInstalledApps()
            }
        ]
    }

    /// Reloads everything from disk / preferences. Serialised on the store queue so it can never interleave with
    /// restore / import / app-menu writes; custom hotkeys load BEFORE the system reload so conflicts are computed
    /// against the fresh custom set. Uses `performReloadAppMenus()` (not `reloadAppMenus()`, which re-enters the queue).
    func reloadAll() async {
        async let queuedReload: Void = reloadAllQueued()
        async let appsTask: Void = refreshInstalledApps()
        _ = await (queuedReload, appsTask)
    }

    private func reloadAllQueued() async {
        try? await enqueueStoreOperation {
            self.loadCustomHotkeys()
            self.reloadSystem()
            self.registerHotkeys()
            self.refreshBackups()
            await self.performReloadAppMenus()
        }
    }

    func refreshInstalledApps() async {
        let apps = await Task.detached(priority: .utility) {
            InstalledApps.scan()
        }.value
        guard !isShutDown, !Task.isCancelled else { return }
        installedApps = apps
    }

    func loadCustomHotkeys() {
        do {
            customHotkeys = try storage.load().map(normalizedCustomHotkey)
            rebuildDerivedState()
            pruneUnreviewedImportedHotkeys()
            if customStorageCorrupted {
                backgroundError = nil
            }
            customStorageCorrupted = false
            customStorageErrorDetail = nil
        } catch {
            customStorageCorrupted = true
            customStorageErrorDetail = error.localizedDescription
            backgroundError = PresentableError(error, title: "Custom Hotkeys Unavailable")
        }
    }

    var pendingImportedReviewIDs: [UUID] {
        importReview.pendingReviewIDs { customHotkeysByID[$0] != nil }
    }

    @MainActor
    func markImportedHotkeyReviewed(_ id: UUID) {
        guard importReview.markReviewed(id) else { return }
        clearSummaryIfResolved()
        revision &+= 1
    }

    func recordImportedGuardedHotkeys(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        importReview.record(ids)
        revision &+= 1
    }

    private func pruneUnreviewedImportedHotkeys() {
        importReview.prune(existingIDs: Set(customHotkeysByID.keys))
        clearSummaryIfResolved()
    }

    private func clearSummaryIfResolved() {
        importReview.clearSummaryIfResolved { customHotkeysByID[$0] != nil }
    }

    func reloadSystem() {
        systemEntries = symbolic.loadEntries()
        rebuildDerivedState()
    }

    @discardableResult
    func enqueueStoreOperation<T: Sendable>(_ operation: @MainActor @Sendable @escaping () async throws -> T) async throws -> T {
        let previous = storeOperationTask
        let task = Task { @MainActor in
            await previous?.value
            return try await operation()
        }
        storeOperationTask = Task { _ = try? await task.value }
        return try await task.value
    }

    func reloadAppMenus() async {
        try? await enqueueStoreOperation {
            await self.performReloadAppMenus()
        }
    }

    func performReloadAppMenus() async {
        isLoadingAppMenus = true
        let provider = appMenus
        let layout = KeyboardLayout.shared
        let entries = await Task.detached(priority: .userInitiated) {
            provider.loadEntries(layout: layout, appName: InstalledApps.displayName(for:))
        }.value
        guard !isShutDown, !Task.isCancelled else {
            isLoadingAppMenus = false
            return
        }
        appMenuEntries = entries
        isLoadingAppMenus = false
        rebuildDerivedState()
    }

    func refreshBackups() {
        let entries = backupManager.listEntries()
        backups = entries.compactMap {
            if case .valid(let backup) = $0 { return backup }
            return nil
        }
        corruptedBackups = entries.compactMap {
            if case .corrupted(let corrupted) = $0 { return corrupted }
            return nil
        }
    }

    // MARK: Safety & Write Guards

    /// Every write goes through here: guarantees a backup exists first.
    func prepareForWrite() throws {
        _ = try prepareForWriteWithStatus()
    }

    /// Guarantees an initial backup exists and returns whether this call created it.
    @discardableResult
    func prepareForWriteWithStatus() throws -> Bool {
        guard !isShutDown else {
            throw ShortcutStoreError.shutDown
        }
        do {
            let created = try backupManager.ensureInitialBackup() != nil
            if created { refreshBackups() }
            return created
        } catch {
            throw ShortcutStoreError.safetyBackupFailed(detail: error.localizedDescription)
        }
    }

    private func performWrite(_ body: () throws -> Void) throws {
        try ensureNoExclusiveOperation()
        try prepareForWrite()
        try body()
    }

    /// Synchronous mutators must not interleave with a restore / profile import that is rewriting state across suspension points.
    private func ensureNoExclusiveOperation() throws {
        guard !isExclusiveOperationInProgress else {
            throw ShortcutStoreError.operationInProgress
        }
    }

    /// Runs `body` with the in-progress flags raised, always lowering them afterwards.
    func withOperationFlags<T>(
        backup: Bool = false,
        exclusive: Bool = false,
        _ body: () async throws -> T
    ) async rethrows -> T {
        if backup { isBackupOperationInProgress = true }
        if exclusive { isExclusiveOperationInProgress = true }
        defer {
            if exclusive { isExclusiveOperationInProgress = false }
            if backup { isBackupOperationInProgress = false }
        }
        return try await body()
    }

    func ensureCustomStorageWritable() throws {
        guard !customStorageCorrupted else {
            throw ShortcutStoreError.customStorageCorrupted(detail: customStorageErrorDetail ?? "")
        }
    }

    private func mutateCustomHotkeys(_ transform: ([CustomHotkey]) throws -> [CustomHotkey]) throws {
        try ensureNoExclusiveOperation()
        try ensureCustomStorageWritable()
        // Compute (and validate) the next state BEFORE any backup is created, so a failed transform never leaves an orphan backup.
        let next = try transform(customHotkeys)
        try performWrite {
            do {
                try applyCommittedCustomHotkeys(next)
            } catch {
                throw ShortcutStoreError.customHotkeySaveFailed(detail: error.localizedDescription)
            }
        }
    }

    func applySystemChanges() {
        _ = startApplySystemChanges()
    }

    func applySystemChangesAndWait() async {
        await startApplySystemChanges().value
    }

    private func startApplySystemChanges() -> Task<Void, Never> {
        reloadSystem()
        systemApplyGeneration &+= 1
        let generation = systemApplyGeneration
        let previous = systemApplyTask
        previous?.cancel()
        let task = Task { @MainActor [weak self] in
            _ = await previous?.value
            guard let self, self.systemApplyGeneration == generation, !Task.isCancelled else { return }
            let ok = await self.activateSettings()
            guard self.systemApplyGeneration == generation, !Task.isCancelled else { return }
            self.needsLogout = !ok
        }
        systemApplyTask = task
        return task
    }

    // MARK: Undo helpers

    private func recordUndo(
        on undoManager: UndoManager?,
        actionName: String,
        handler: @escaping @MainActor @Sendable (ShortcutStore) -> Void
    ) {
        guard let undoManager else { return }
        let needsManualGroup = !undoManager.groupsByEvent && undoManager.groupingLevel == 0
        if needsManualGroup {
            undoManager.beginUndoGrouping()
        }
        undoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                handler(target)
            }
        }
        if !undoManager.isUndoing && !undoManager.isRedoing {
            undoManager.setActionName(actionName)
        }
        if needsManualGroup {
            undoManager.endUndoGrouping()
        }
    }

    private func systemShortcutSnapshot(id: Int) -> (combo: KeyCombo?, enabled: Bool, wasCustomized: Bool) {
        if let existing = entry(id: ShortcutEntry.id(forSystem: id)) {
            return (existing.combo, existing.isEnabled, existing.isCustomized)
        }
        let info = SymbolicHotKeysCatalog.byID[id]
        return (info?.defaultCombo, info?.defaultEnabled ?? false, false)
    }

    private func restoreSystemShortcutState(
        id: Int,
        combo: KeyCombo?,
        enabled: Bool,
        wasCustomized: Bool,
        undoManager: UndoManager?
    ) {
        do {
            if !wasCustomized {
                try resetSystemShortcut(id: id, undoManager: undoManager)
            } else {
                try setSystemShortcut(id: id, combo: combo, enabled: enabled, undoManager: undoManager)
            }
        } catch {
            if !isShutDown {
                backgroundError = PresentableError(error, title: "Undo Failed")
            }
        }
    }

    private func registerAppMenuUndo(
        domain: String,
        from currentItems: [String: String],
        to targetItems: [String: String],
        actionName: String,
        undoManager: UndoManager?
    ) {
        guard let undoManager else { return }
        let undoRef = UndoManagerRef(undoManager)
        recordUndo(on: undoManager, actionName: actionName) { target in
            // Re-register the inverse synchronously while `isUndoing` / `isRedoing` is true so Foundation
            // places it on the Redo / Undo stack before the async store snapshot task runs.
            target.registerAppMenuUndo(
                domain: domain,
                from: targetItems,
                to: currentItems,
                actionName: actionName,
                undoManager: undoRef.value
            )
            target.enqueueAppMenuDomainSnapshot(domain: domain, items: targetItems)
        }
    }

    private func enqueueAppMenuDomainSnapshot(domain: String, items: [String: String]) {
        let previous = storeOperationTask
        storeOperationTask = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            await self.applyAppMenuDomainSnapshot(domain: domain, items: items)
        }
    }

    private func applyAppMenuDomainSnapshot(domain: String, items: [String: String]) async {
        guard !isShutDown else { return }
        do {
            try prepareForWrite()
            try appMenus.replace(domain: domain, with: items.isEmpty ? nil : items)
            await performReloadAppMenus()
        } catch {
            if !isShutDown {
                backgroundError = PresentableError(error, title: "Undo Failed")
            }
        }
    }

    // MARK: System shortcuts

    func setSystemShortcut(id: Int, combo: KeyCombo?, enabled: Bool, undoManager: UndoManager? = nil) throws {
        let prior = systemShortcutSnapshot(id: id)
        try performWrite {
            try symbolic.setShortcut(id: id, combo: combo, enabled: enabled, layout: KeyboardLayout.shared)
        }
        applySystemChanges()
        let targetUndo = undoManager ?? self.undoManager
        let undoRef = UndoManagerRef(targetUndo)
        let actionName = combo == nil ? "Clear Shortcut" : "Change Shortcut"
        recordUndo(on: targetUndo, actionName: actionName) { target in
            target.restoreSystemShortcutState(
                id: id,
                combo: prior.combo,
                enabled: prior.enabled,
                wasCustomized: prior.wasCustomized,
                undoManager: undoRef.value
            )
        }
    }

    func setSystemEnabled(id: Int, enabled: Bool, undoManager: UndoManager? = nil) throws {
        let prior = systemShortcutSnapshot(id: id)
        try performWrite {
            try symbolic.setEnabled(id: id, enabled: enabled)
        }
        applySystemChanges()
        let targetUndo = undoManager ?? self.undoManager
        let undoRef = UndoManagerRef(targetUndo)
        let actionName = enabled ? "Enable Shortcut" : "Disable Shortcut"
        recordUndo(on: targetUndo, actionName: actionName) { target in
            target.restoreSystemShortcutState(
                id: id,
                combo: prior.combo,
                enabled: prior.enabled,
                wasCustomized: prior.wasCustomized,
                undoManager: undoRef.value
            )
        }
    }

    func resetSystemShortcut(id: Int, undoManager: UndoManager? = nil) throws {
        let prior = systemShortcutSnapshot(id: id)
        try performWrite {
            try symbolic.resetToDefault(id: id)
        }
        applySystemChanges()
        guard prior.wasCustomized else { return }
        let targetUndo = undoManager ?? self.undoManager
        let undoRef = UndoManagerRef(targetUndo)
        recordUndo(on: targetUndo, actionName: "Reset Shortcut") { target in
            target.restoreSystemShortcutState(
                id: id,
                combo: prior.combo,
                enabled: prior.enabled,
                wasCustomized: true,
                undoManager: undoRef.value
            )
        }
    }

    // MARK: App menu shortcuts

    /// Adds or updates an app menu shortcut. If `oldTitle` differs, the old entry is removed.
    func setAppMenuShortcut(
        domain: String,
        menuTitle: String,
        combo: KeyCombo,
        replacing oldTitle: String? = nil,
        undoManager: UndoManager? = nil
    ) async throws {
        let undoRef = UndoManagerRef(undoManager ?? self.undoManager)
        try await enqueueStoreOperation {
            let trimmedTitle = menuTitle.trimmingCharacters(in: .whitespaces)
            let beforeItems = self.appMenus.shortcuts(in: domain)
            let isEditingExisting = oldTitle != nil || beforeItems[trimmedTitle] != nil
            try self.prepareForWrite()
            do {
                try self.appMenus.set(menuTitle: trimmedTitle, combo: combo, domain: domain, layout: KeyboardLayout.shared)
                if let oldTitle, oldTitle != trimmedTitle {
                    try self.appMenus.remove(menuTitle: oldTitle, domain: domain)
                }
            } catch {
                await self.performReloadAppMenus()
                throw error
            }
            let afterItems = self.appMenus.shortcuts(in: domain)
            await self.performReloadAppMenus()
            if beforeItems != afterItems {
                let actionName = isEditingExisting ? "Edit App Menu Shortcut" : "Add App Menu Shortcut"
                self.registerAppMenuUndo(
                    domain: domain,
                    from: afterItems,
                    to: beforeItems,
                    actionName: actionName,
                    undoManager: undoRef.value
                )
            }
        }
    }

    func removeAppMenuShortcut(domain: String, menuTitle: String, undoManager: UndoManager? = nil) async throws {
        let undoRef = UndoManagerRef(undoManager ?? self.undoManager)
        try await enqueueStoreOperation {
            let beforeItems = self.appMenus.shortcuts(in: domain)
            try self.prepareForWrite()
            do {
                try self.appMenus.remove(menuTitle: menuTitle, domain: domain)
            } catch {
                await self.performReloadAppMenus()
                throw error
            }
            let afterItems = self.appMenus.shortcuts(in: domain)
            await self.performReloadAppMenus()
            if beforeItems != afterItems {
                self.registerAppMenuUndo(
                    domain: domain,
                    from: afterItems,
                    to: beforeItems,
                    actionName: "Delete App Menu Shortcut",
                    undoManager: undoRef.value
                )
            }
        }
    }

    // MARK: Custom hotkeys

    private func validateCustomHotkey(_ hotkey: CustomHotkey) throws {
        do {
            try hotkey.validate()
        } catch {
            throw ShortcutStoreError.invalidCustomHotkey(detail: error.localizedDescription)
        }
    }

    func normalizedCustomHotkey(_ hotkey: CustomHotkey) -> CustomHotkey {
        ProfileImportPlanner.normalizedCustomHotkey(hotkey)
    }

    func addCustomHotkey(_ hotkey: CustomHotkey, undoManager: UndoManager? = nil) throws {
        guard !isShutDown else {
            throw ShortcutStoreError.shutDown
        }
        try ensureNoExclusiveOperation()
        try ensureCustomStorageWritable()
        try validateCustomHotkey(hotkey)
        let normalized = normalizedCustomHotkey(hotkey)
        try mutateCustomHotkeys { current in
            var next = current
            next.append(normalized)
            return next
        }
        let targetUndo = undoManager ?? self.undoManager
        let undoRef = UndoManagerRef(targetUndo)
        let addedID = normalized.id
        recordUndo(on: targetUndo, actionName: "Add Custom Hotkey") { target in
            do {
                try target.deleteCustomHotkey(id: addedID, undoManager: undoRef.value)
            } catch {
                if !target.isShutDown {
                    target.backgroundError = PresentableError(error, title: "Undo Failed")
                }
            }
        }
    }

    func updateCustomHotkey(_ hotkey: CustomHotkey, undoManager: UndoManager? = nil, actionName: String? = nil) throws {
        guard !isShutDown else {
            throw ShortcutStoreError.shutDown
        }
        try ensureNoExclusiveOperation()
        try ensureCustomStorageWritable()
        try validateCustomHotkey(hotkey)
        let previous = customHotkey(id: hotkey.id)
        let wasUnreviewed = unreviewedImportedHotkeyIDs.contains(hotkey.id)
        try mutateCustomHotkeys { current in
            guard let i = current.firstIndex(where: { $0.id == hotkey.id }) else {
                throw ShortcutStoreError.customHotkeyNotFound(hotkey.id)
            }
            var next = current
            next[i] = normalizedCustomHotkey(hotkey)
            return next
        }
        guard let previous else { return }
        let targetUndo = undoManager ?? self.undoManager
        let undoRef = UndoManagerRef(targetUndo)
        let resolvedActionName = actionName ?? "Edit Custom Hotkey"
        recordUndo(on: targetUndo, actionName: resolvedActionName) { target in
            do {
                try target.updateCustomHotkey(previous, undoManager: undoRef.value, actionName: resolvedActionName)
                if wasUnreviewed {
                    target.recordImportedGuardedHotkeys([previous.id])
                }
            } catch {
                if !target.isShutDown {
                    target.backgroundError = PresentableError(error, title: "Undo Failed")
                }
            }
        }
    }

    func deleteCustomHotkey(id: UUID, undoManager: UndoManager? = nil) throws {
        let deletedIndex = customHotkeys.firstIndex(where: { $0.id == id })
        let deleted = deletedIndex.map { customHotkeys[$0] }
        let wasUnreviewed = unreviewedImportedHotkeyIDs.contains(id)
        try mutateCustomHotkeys { current in
            current.filter { $0.id != id }
        }
        importReview.forget(id)
        clearSummaryIfResolved()
        guard let deleted else { return }
        let targetUndo = undoManager ?? self.undoManager
        let undoRef = UndoManagerRef(targetUndo)
        recordUndo(on: targetUndo, actionName: "Delete Custom Hotkey") { target in
            do {
                try target.restoreDeletedCustomHotkey(
                    deleted,
                    at: deletedIndex,
                    wasUnreviewed: wasUnreviewed,
                    undoManager: undoRef.value
                )
            } catch {
                if !target.isShutDown {
                    target.backgroundError = PresentableError(error, title: "Undo Failed")
                }
            }
        }
    }

    private func restoreDeletedCustomHotkey(
        _ hotkey: CustomHotkey,
        at index: Int?,
        wasUnreviewed: Bool,
        undoManager: UndoManager?
    ) throws {
        guard !isShutDown else {
            throw ShortcutStoreError.shutDown
        }
        try ensureNoExclusiveOperation()
        try ensureCustomStorageWritable()
        try validateCustomHotkey(hotkey)
        let normalized = normalizedCustomHotkey(hotkey)
        try mutateCustomHotkeys { current in
            var next = current.filter { $0.id != normalized.id }
            if let index, index >= 0, index <= next.count {
                next.insert(normalized, at: index)
            } else {
                next.append(normalized)
            }
            return next
        }
        if wasUnreviewed {
            recordImportedGuardedHotkeys([normalized.id])
        }
        let targetUndo = undoManager ?? self.undoManager
        let undoRef = UndoManagerRef(targetUndo)
        let restoredID = normalized.id
        recordUndo(on: targetUndo, actionName: "Add Custom Hotkey") { target in
            do {
                try target.deleteCustomHotkey(id: restoredID, undoManager: undoRef.value)
            } catch {
                if !target.isShutDown {
                    target.backgroundError = PresentableError(error, title: "Undo Failed")
                }
            }
        }
    }

    func upsertCustomHotkeys(_ items: [CustomHotkey]) throws {
        guard !isShutDown else {
            throw ShortcutStoreError.shutDown
        }
        try ensureNoExclusiveOperation()
        try ensureCustomStorageWritable()
        for item in items {
            try validateCustomHotkey(item)
        }
        try mutateCustomHotkeys { current in
            var next = current
            for rawItem in items {
                let item = normalizedCustomHotkey(rawItem)
                if let i = next.firstIndex(where: { $0.id == item.id }) {
                    next[i] = item
                } else {
                    next.append(item)
                }
            }
            return next
        }
    }

    func run(_ action: HotkeyAction, hotkeyID: UUID? = nil) async {
        let result = await ActionRunner.run(action)
        guard !Task.isCancelled, !isShutDown else { return }
        if let hotkeyID, customHotkey(id: hotkeyID) == nil { return }
        let message = result.success
            ? (result.output.isEmpty ? "\(action.kind.label) succeeded" : result.output)
            : (result.output.isEmpty ? "Action failed" : result.output)
        lastActionFeedback = ActionFeedback(message: message, isError: !result.success, hotkeyID: hotkeyID)
        if !result.success { ActionRunner.logger.error("Action failed: \(result.output, privacy: .public)") }
    }

    func applyCommittedCustomHotkeys(_ next: [CustomHotkey]) throws {
        try storage.save(next)
        customHotkeys = next
        rebuildDerivedState()
        registerHotkeys()
    }

    /// (Re)registers all enabled custom hotkeys with Carbon.
    func registerHotkeys() {
        unregisterHotkeys()
        hotkeyErrors.removeAll()
        guard liveHotkeys, !isShutDown, !customHotkeysPaused, !isRecording else { return }
        var registered: [UInt32] = []
        for hotkey in customHotkeys where hotkey.isEnabled {
            guard let combo = hotkey.combo else { continue }
            let action = hotkey.action
            let hotkeyID = hotkey.id
            do {
                let token = try hotKeyRegistry.register(combo) { [weak self] in
                    Task { await self?.run(action, hotkeyID: hotkeyID) }
                }
                registered.append(token)
            } catch {
                hotkeyErrors[hotkey.id] = error.localizedDescription
            }
        }
        if !registered.isEmpty {
            let tokensToStore = registered
            registeredTokenBox.withLock { $0.append(contentsOf: tokensToStore) }
        }
    }
}
