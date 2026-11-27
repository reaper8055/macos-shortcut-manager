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
    private(set) var conflictGroups: [ConflictGroup] = []
    private(set) var conflictingIDs: Set<String> = []
    private(set) var hotkeyErrors: [UUID: String] = [:]
    private(set) var installedApps: [AppInfo] = []
    private(set) var backups: [Backup] = []
    private(set) var corruptedBackups: [CorruptedBackup] = []
    private(set) var isBackupOperationInProgress = false
    private(set) var isLoadingAppMenus = false
    private(set) var customStorageCorrupted = false
    private(set) var revision: Int = 0
    var lastImportWarnings: [String] = []
    var lastImportSummary: ImportSummary?
    private(set) var unreviewedImportedHotkeyIDs: Set<UUID> = []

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

    var customEntries: [ShortcutEntry] { customHotkeys.map { $0.makeShortcutEntry() } }

    var allEntries: [ShortcutEntry] { systemEntries + appMenuEntries + customEntries }

    var systemCategories: [String] {
        Array(Set(systemEntries.map(\.category))).sorted()
    }

    var appMenuDomains: [(domain: String, name: String)] {
        var seen: [String: String] = [:]
        for e in appMenuEntries { if case .appMenu(let d, _) = e.source { seen[d] = e.category } }
        return seen.map { ($0.key, $0.value) }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func entry(id: String) -> ShortcutEntry? { allEntries.first { $0.id == id } }

    func customHotkey(id: UUID) -> CustomHotkey? { customHotkeys.first { $0.id == id } }

    enum EntryScope: Hashable, Sendable {
        case all
        case conflicts
        case systemAll
        case systemCategory(String)
        case appMenusAll
        case appMenuDomain(String)
        case custom
    }

    /// Display category shown in tables and category filter menus (action kind label for custom hotkeys).
    func displayCategory(for entry: ShortcutEntry) -> String {
        if case .custom(let id) = entry.source, let hotkey = customHotkey(id: id) {
            return hotkey.action.kind.label
        }
        return entry.category
    }

    private func baseEntries(for scope: EntryScope) -> [ShortcutEntry] {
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

    func baseEntriesCount(for scope: EntryScope) -> Int {
        baseEntries(for: scope).count
    }

    nonisolated private static let knownSystemCategories: Set<String> = Set(
        SymbolicHotKeysCatalog.all.map(\.category)
    ).union(["Other"])

    /// Available category / action-kind filter values and counts for `scope` narrowed by `sourceFilter`.
    func availableFilterCategories(
        for scope: EntryScope,
        sourceFilter: ShortcutSourceFilter = .all
    ) -> [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for entry in baseEntries(for: scope) where sourceFilter.matches(entry.source) {
            counts[displayCategory(for: entry), default: 0] += 1
        }
        return counts
            .map { (name: $0.key, count: $0.value) }
            .sorted {
                let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
                if cmp == .orderedSame {
                    return $0.name < $1.name
                }
                return cmp == .orderedAscending
            }
    }

    /// Available metadata-enriched category options for `scope` narrowed by `sourceFilter`.
    func availableFilterCategoryItems(
        for scope: EntryScope,
        sourceFilter: ShortcutSourceFilter = .all
    ) -> [FilterCategoryItem] {
        var buckets: [String: (count: Int, kind: ShortcutCategoryKind, systemImage: String)] = [:]
        for entry in baseEntries(for: scope) where sourceFilter.matches(entry.source) {
            let name = displayCategory(for: entry)
            if var existing = buckets[name] {
                existing.count += 1
                buckets[name] = existing
            } else {
                let metadata = entryCategoryMetadata(for: entry, displayName: name)
                buckets[name] = (count: 1, kind: metadata.kind, systemImage: metadata.systemImage)
            }
        }
        return buckets
            .map { key, value in
                FilterCategoryItem(
                    name: key,
                    count: value.count,
                    kind: value.kind,
                    systemImage: value.systemImage
                )
            }
            .sorted {
                let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
                if cmp == .orderedSame {
                    return $0.name < $1.name
                }
                return cmp == .orderedAscending
            }
    }

    private func entryCategoryMetadata(
        for entry: ShortcutEntry,
        displayName: String
    ) -> (kind: ShortcutCategoryKind, systemImage: String) {
        switch entry.source {
        case .system:
            return (.systemGroup, SidebarItem.icon(forSystemCategory: displayName))
        case .appMenu(let domain, _):
            let icon = domain == PreferenceDomains.global ? "globe" : "app"
            return (.application, icon)
        case .custom(let id):
            let icon = customHotkey(id: id)?.action.kind.systemImage ?? "bolt.fill"
            return (.actionType, icon)
        }
    }

    /// Infers category domain kind and SF Symbol for a preserved category filter with 0 matches in the active scope.
    nonisolated static func inferredCategoryMetadata(
        for categoryName: String
    ) -> (kind: ShortcutCategoryKind, systemImage: String) {
        if let actionKind = HotkeyAction.Kind.allCases.first(where: { $0.label == categoryName }) {
            return (.actionType, actionKind.systemImage)
        }
        if categoryName == "All Applications" {
            return (.application, "globe")
        }
        if knownSystemCategories.contains(categoryName) {
            return (.systemGroup, SidebarItem.icon(forSystemCategory: categoryName))
        }
        return (.application, "tag")
    }

    private func entryMatchesCriteria(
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

        let trimmedQuery = criteria.trimmedQuery
        let additionalCategory: String? = if case .custom = entry.source {
            displayCategory(for: entry)
        } else {
            nil
        }
        return entry.matches(
            query: trimmedQuery,
            comboFilter: criteria.comboFilter,
            additionalSearchCategory: additionalCategory,
            layout: layout
        )
    }

    func filteredEntries(
        scope: EntryScope = .all,
        criteria: ShortcutFilterCriteria,
        layout: KeyboardLayout = .shared
    ) -> [ShortcutEntry] {
        let base = baseEntries(for: scope)
        if criteria.isEmpty {
            return base
        }
        return base.filter { entryMatchesCriteria($0, criteria: criteria, layout: layout) }
    }

    func filteredEntries(
        scope: EntryScope = .all,
        query: String = "",
        comboFilter: KeyCombo? = nil,
        enabledOnly: Bool = false,
        layout: KeyboardLayout = .shared
    ) -> [ShortcutEntry] {
        filteredEntries(
            scope: scope,
            criteria: ShortcutFilterCriteria(
                query: query,
                comboFilter: comboFilter,
                enabledFilter: enabledOnly ? .enabled : .all
            ),
            layout: layout
        )
    }

    func filteredConflictGroups(
        criteria: ShortcutFilterCriteria,
        layout: KeyboardLayout = .shared
    ) -> [ConflictGroup] {
        guard !criteria.isEmpty else { return conflictGroups }
        return conflictGroups.filter { group in
            group.entries.contains { entryMatchesCriteria($0, criteria: criteria, layout: layout) }
        }
    }

    func filteredConflictGroups(
        query: String = "",
        comboFilter: KeyCombo? = nil,
        layout: KeyboardLayout = .shared
    ) -> [ConflictGroup] {
        filteredConflictGroups(
            criteria: ShortcutFilterCriteria(query: query, comboFilter: comboFilter),
            layout: layout
        )
    }

    func conflicts(for combo: KeyCombo, scope: String?, excluding id: String?) -> [ShortcutEntry] {
        ConflictDetector.conflicts(for: combo, scope: scope, excluding: id, in: allEntries)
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

    func reloadAll() async {
        reloadSystem()
        loadCustomHotkeys()
        registerHotkeys()
        refreshBackups()
        async let appMenusTask: Void = reloadAppMenus()
        async let appsTask: Void = refreshInstalledApps()
        _ = await (appMenusTask, appsTask)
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
            pruneUnreviewedImportedHotkeys()
            revision &+= 1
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
        guard let summary = lastImportSummary else { return [] }
        return summary.disabledByGuardIDs.filter {
            unreviewedImportedHotkeyIDs.contains($0) && customHotkey(id: $0) != nil
        }
    }

    @MainActor
    func markImportedHotkeyReviewed(_ id: UUID) {
        guard unreviewedImportedHotkeyIDs.remove(id) != nil else { return }
        if let summary = lastImportSummary,
           pendingImportedReviewIDs.isEmpty,
           summary.skippedMessages.isEmpty {
            lastImportSummary = nil
        }
        revision &+= 1
    }

    func recordImportedGuardedHotkeys(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        unreviewedImportedHotkeyIDs.formUnion(ids)
        revision &+= 1
    }

    private func pruneUnreviewedImportedHotkeys() {
        let existingIDs = Set(customHotkeys.map(\.id))
        unreviewedImportedHotkeyIDs.formIntersection(existingIDs)
        if let summary = lastImportSummary,
           !summary.disabledByGuardIDs.isEmpty,
           pendingImportedReviewIDs.isEmpty,
           summary.skippedMessages.isEmpty {
            lastImportSummary = nil
        }
    }

    func reloadSystem() {
        systemEntries = symbolic.loadEntries()
        recomputeConflicts()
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
        recomputeConflicts()
    }

    private func recomputeConflicts() {
        conflictGroups = ConflictDetector.detect(allEntries)
        conflictingIDs = Set(conflictGroups.flatMap { $0.entries.map(\.id) })
        revision &+= 1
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
        try prepareForWrite()
        try body()
    }

    func ensureCustomStorageWritable() throws {
        guard !customStorageCorrupted else {
            throw ShortcutStoreError.customStorageCorrupted(detail: customStorageErrorDetail ?? "")
        }
    }

    private func mutateCustomHotkeys(_ transform: ([CustomHotkey]) throws -> [CustomHotkey]) throws {
        try ensureCustomStorageWritable()
        try performWrite {
            let next = try transform(customHotkeys)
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

    // MARK: System shortcuts

    func setSystemShortcut(id: Int, combo: KeyCombo?, enabled: Bool) throws {
        try performWrite {
            try symbolic.setShortcut(id: id, combo: combo, enabled: enabled, layout: KeyboardLayout.shared)
        }
        applySystemChanges()
    }

    func setSystemEnabled(id: Int, enabled: Bool) throws {
        try performWrite {
            try symbolic.setEnabled(id: id, enabled: enabled)
        }
        applySystemChanges()
    }

    func resetSystemShortcut(id: Int) throws {
        try performWrite {
            try symbolic.resetToDefault(id: id)
        }
        applySystemChanges()
    }

    // MARK: App menu shortcuts

    /// Adds or updates an app menu shortcut. If `oldTitle` differs, the old entry is removed.
    func setAppMenuShortcut(domain: String, menuTitle: String, combo: KeyCombo, replacing oldTitle: String? = nil) async throws {
        try await enqueueStoreOperation {
            let trimmedTitle = menuTitle.trimmingCharacters(in: .whitespaces)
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
            await self.performReloadAppMenus()
        }
    }

    func removeAppMenuShortcut(domain: String, menuTitle: String) async throws {
        try await enqueueStoreOperation {
            try self.prepareForWrite()
            do {
                try self.appMenus.remove(menuTitle: menuTitle, domain: domain)
            } catch {
                await self.performReloadAppMenus()
                throw error
            }
            await self.performReloadAppMenus()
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

    func addCustomHotkey(_ hotkey: CustomHotkey) throws {
        guard !isShutDown else {
            throw ShortcutStoreError.shutDown
        }
        try ensureCustomStorageWritable()
        try validateCustomHotkey(hotkey)
        try mutateCustomHotkeys { current in
            var next = current
            next.append(normalizedCustomHotkey(hotkey))
            return next
        }
    }

    func updateCustomHotkey(_ hotkey: CustomHotkey) throws {
        guard !isShutDown else {
            throw ShortcutStoreError.shutDown
        }
        try ensureCustomStorageWritable()
        try validateCustomHotkey(hotkey)
        try mutateCustomHotkeys { current in
            guard let i = current.firstIndex(where: { $0.id == hotkey.id }) else {
                throw ShortcutStoreError.customHotkeyNotFound(hotkey.id)
            }
            var next = current
            next[i] = normalizedCustomHotkey(hotkey)
            return next
        }
    }

    func deleteCustomHotkey(id: UUID) throws {
        try mutateCustomHotkeys { current in
            current.filter { $0.id != id }
        }
        unreviewedImportedHotkeyIDs.remove(id)
        if let summary = lastImportSummary,
           !summary.disabledByGuardIDs.isEmpty,
           pendingImportedReviewIDs.isEmpty,
           summary.skippedMessages.isEmpty {
            lastImportSummary = nil
        }
    }

    func upsertCustomHotkeys(_ items: [CustomHotkey]) throws {
        guard !isShutDown else {
            throw ShortcutStoreError.shutDown
        }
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
        registerHotkeys()
        recomputeConflicts()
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

    // MARK: Backups

    func loadBackupPayload(_ backup: Backup) throws -> BackupPayload {
        try backupManager.loadPayload(backup)
    }

    func currentLiveBackupPayload() -> BackupPayload {
        let capturedCustomHotkeys: [CustomHotkey]? = customStorageCorrupted ? nil : customHotkeys
        return StoreSnapshot.capture(
            symbolic: symbolic,
            appMenus: appMenus,
            customHotkeys: capturedCustomHotkeys,
            customStorage: nil
        ).makeBackupPayload(reason: "Current Live Settings")
    }

    func createBackup(reason: String = BackupManager.manualBackupReason) async throws {
        try await enqueueStoreOperation {
            guard !self.isShutDown else {
                throw ShortcutStoreError.shutDown
            }
            self.isBackupOperationInProgress = true
            defer {
                self.isBackupOperationInProgress = false
                self.refreshBackups()
            }
            let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw ShortcutStoreError.emptyBackupName
            }
            guard trimmed.unicodeScalars.allSatisfy({
                !CharacterSet.controlCharacters.contains($0)
                    && !CharacterSet.newlines.contains($0)
                    && !MenuShortcutValidator.isBidiControlScalar($0)
            }) else {
                throw ShortcutStoreError.backupFailed(detail: "Backup name contains invalid characters.")
            }
            do {
                try self.backupManager.createSnapshot(reason: trimmed, kind: .manual)
            } catch {
                throw ShortcutStoreError.backupFailed(detail: error.localizedDescription)
            }
        }
    }

    func restore(_ backup: Backup) async throws {
        try await enqueueStoreOperation {
            guard !self.isShutDown else {
                throw ShortcutStoreError.shutDown
            }
            self.isBackupOperationInProgress = true
            defer {
                self.isBackupOperationInProgress = false
                self.refreshBackups()
            }
            // Validate target snapshot BEFORE creating pre-restore safety snapshot so damaged backups never leave orphans.
            _ = try self.backupManager.loadPayload(backup)
            try self.backupManager.createSnapshot(
                reason: "Before restoring \(backup.id)",
                kind: .automatic,
                allowCorruptCustomStorage: self.customStorageCorrupted
            )
            try self.backupManager.restore(backup)
            self.backgroundError = nil
            self.lastImportSummary = nil
            self.lastImportWarnings = []
            self.loadCustomHotkeys()
            self.registerHotkeys()
            await self.applySystemChangesAndWait()
            await self.performReloadAppMenus()
        }
    }

    func deleteBackup(_ backup: Backup) async throws {
        try await enqueueStoreOperation {
            guard !self.isShutDown else {
                throw ShortcutStoreError.shutDown
            }
            self.isBackupOperationInProgress = true
            defer {
                self.isBackupOperationInProgress = false
                self.refreshBackups()
            }
            do {
                try self.backupManager.delete(backup)
            } catch {
                throw ShortcutStoreError.backupDeleteFailed(detail: error.localizedDescription)
            }
        }
    }

    func deleteCorruptedBackup(_ entry: CorruptedBackup) async throws {
        try await enqueueStoreOperation {
            guard !self.isShutDown else {
                throw ShortcutStoreError.shutDown
            }
            self.isBackupOperationInProgress = true
            defer {
                self.isBackupOperationInProgress = false
                self.refreshBackups()
            }
            do {
                try self.backupManager.deleteCorrupted(entry)
            } catch {
                throw ShortcutStoreError.backupDeleteFailed(detail: error.localizedDescription)
            }
        }
    }
}
