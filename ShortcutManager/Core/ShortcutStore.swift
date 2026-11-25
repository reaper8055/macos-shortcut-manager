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
    private(set) var isLoadingAppMenus = false
    private(set) var customStorageCorrupted = false
    var lastImportWarnings: [String] = []

    /// Shown in an alert when non-nil.
    var lastError: String?
    /// Set when activateSettings failed: changes apply after logout.
    var needsLogout = false
    /// Last result of "Test action" / hotkey run.
    var lastActionMessage: String? {
        didSet {
            if lastActionMessage == nil { lastActionHotkeyID = nil }
        }
    }
    /// ID of the custom hotkey that produced `lastActionMessage`, when triggered for a specific hotkey.
    private(set) var lastActionHotkeyID: UUID?

    var customHotkeysPaused: Bool = UserDefaults.standard.bool(forKey: AppSettingsKey.customHotkeysPaused) {
        didSet {
            UserDefaults.standard.set(customHotkeysPaused, forKey: AppSettingsKey.customHotkeysPaused)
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
    private let activateSettings: @MainActor () async -> Bool
    private var hotkeyTokens: [UInt32] = []
    private let registeredTokenBox = OSAllocatedUnfairLock<[UInt32]>(initialState: [])
    private var isShutDown = false
    private var appMenuOperationTask: Task<Void, Never>?
    private var systemApplyGeneration: UInt64 = 0
    private var systemApplyTask: Task<Void, Never>?

    deinit {
        let tokens = registeredTokenBox.withLock { tokens -> [UInt32] in
            let copy = tokens
            tokens.removeAll()
            return copy
        }
        if !tokens.isEmpty {
            Task { @MainActor in
                let center = HotKeyCenter.shared
                tokens.forEach(center.unregister)
            }
        }
    }

    init(backend: PreferencesBackend = CFPreferencesBackend.shared,
         storage: CustomHotkeyStorage = .default,
         backupDirectory: URL = BackupManager.defaultDirectory,
         candidateDomains: @escaping @Sendable () -> [String] = AppMenuShortcutsProvider.defaultCandidateDomains,
         liveHotkeys: Bool = true,
         activateSettings: @escaping @MainActor () async -> Bool = { await SettingsActivator.activate() }) {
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
        self.activateSettings = activateSettings
    }

    // MARK: Derived

    var customEntries: [ShortcutEntry] { customHotkeys.map(CustomHotkeyStorage.entry(for:)) }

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

    func conflicts(for combo: KeyCombo, scope: String?, excluding id: String?) -> [ShortcutEntry] {
        ConflictDetector.conflicts(for: combo, scope: scope, excluding: id, in: allEntries)
    }

    /// Tears down active tasks and unregisters any Carbon hotkeys owned by this store.
    func shutdown() {
        isShutDown = true
        systemApplyTask?.cancel()
        systemApplyTask = nil
        appMenuOperationTask?.cancel()
        appMenuOperationTask = nil
        unregisterHotkeys()
    }

    private func unregisterHotkeys() {
        guard !hotkeyTokens.isEmpty else { return }
        let center = HotKeyCenter.shared
        hotkeyTokens.forEach(center.unregister)
        hotkeyTokens.removeAll()
        registeredTokenBox.withLock { $0.removeAll() }
    }

    // MARK: Loading

    func start() {
        isShutDown = false
        loadCustomHotkeys()
        reloadSystem()
        registerHotkeys()
        refreshBackups()
        Task {
            guard !isShutDown else { return }
            await reloadAppMenus()
        }
        Task {
            guard !isShutDown else { return }
            await refreshInstalledApps()
        }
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
        installedApps = apps
    }

    func loadCustomHotkeys() {
        do {
            customHotkeys = try storage.load()
            customStorageCorrupted = false
        } catch {
            customStorageCorrupted = true
            lastError = error.localizedDescription
        }
    }

    func reloadSystem() {
        systemEntries = symbolic.loadEntries()
        recomputeConflicts()
    }

    func enqueueAppMenuOperation<T: Sendable>(_ operation: @MainActor @Sendable @escaping () async -> T) async -> T {
        let previous = appMenuOperationTask
        let task = Task { @MainActor in
            await previous?.value
            return await operation()
        }
        appMenuOperationTask = Task { _ = await task.value }
        return await task.value
    }

    func reloadAppMenus() async {
        await enqueueAppMenuOperation {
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
        appMenuEntries = entries
        isLoadingAppMenus = false
        recomputeConflicts()
    }

    private func recomputeConflicts() {
        conflictGroups = ConflictDetector.detect(allEntries)
        conflictingIDs = Set(conflictGroups.flatMap { $0.entries.map(\.id) })
    }

    func refreshBackups() { backups = backupManager.list() }

    // MARK: Safety

    /// Every write goes through here: guarantees a backup exists first.
    func prepareForWrite() -> Bool {
        prepareForWriteWithStatus().succeeded
    }

    /// Guarantees an initial backup exists and reports whether this call created it.
    func prepareForWriteWithStatus() -> (succeeded: Bool, createdInitialBackup: Bool) {
        do {
            let created = try backupManager.ensureInitialBackup() != nil
            if created { refreshBackups() }
            return (true, created)
        } catch {
            lastError = "Couldn't create a safety backup, so no changes were made.\n\(error.localizedDescription)"
            return (false, false)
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

    @discardableResult
    func setSystemShortcut(id: Int, combo: KeyCombo?, enabled: Bool) -> Bool {
        guard prepareForWrite() else { return false }
        do {
            try symbolic.setShortcut(id: id, combo: combo, enabled: enabled, layout: KeyboardLayout.shared)
        } catch {
            lastError = error.localizedDescription
            return false
        }
        applySystemChanges()
        return true
    }

    @discardableResult
    func setSystemEnabled(id: Int, enabled: Bool) -> Bool {
        guard prepareForWrite() else { return false }
        do {
            try symbolic.setEnabled(id: id, enabled: enabled)
        } catch {
            lastError = error.localizedDescription
            return false
        }
        applySystemChanges()
        return true
    }

    @discardableResult
    func resetSystemShortcut(id: Int) -> Bool {
        guard prepareForWrite() else { return false }
        do {
            try symbolic.resetToDefault(id: id)
        } catch {
            lastError = error.localizedDescription
            return false
        }
        applySystemChanges()
        return true
    }

    // MARK: App menu shortcuts

    /// Adds or updates an app menu shortcut. If `oldTitle` differs, the old entry is removed.
    @discardableResult
    func setAppMenuShortcut(domain: String, menuTitle: String, combo: KeyCombo, replacing oldTitle: String? = nil) async -> Bool {
        await enqueueAppMenuOperation {
            let trimmedTitle = menuTitle.trimmingCharacters(in: .whitespaces)
            guard self.prepareForWrite() else { return false }
            do {
                try self.appMenus.set(menuTitle: trimmedTitle, combo: combo, domain: domain, layout: KeyboardLayout.shared)
                if let oldTitle, oldTitle != trimmedTitle {
                    try self.appMenus.remove(menuTitle: oldTitle, domain: domain)
                }
            } catch {
                self.lastError = error.localizedDescription
                await self.performReloadAppMenus()
                return false
            }
            await self.performReloadAppMenus()
            return true
        }
    }

    @discardableResult
    func removeAppMenuShortcut(domain: String, menuTitle: String) async -> Bool {
        await enqueueAppMenuOperation {
            guard self.prepareForWrite() else { return false }
            do {
                try self.appMenus.remove(menuTitle: menuTitle, domain: domain)
            } catch {
                self.lastError = error.localizedDescription
                await self.performReloadAppMenus()
                return false
            }
            await self.performReloadAppMenus()
            return true
        }
    }

    // MARK: Custom hotkeys

    func normalizedCustomHotkey(_ hotkey: CustomHotkey) -> CustomHotkey {
        var copy = hotkey
        copy.combo?.modifiers.remove(.function)
        copy.combo?.modifiers.remove(.numericPad)
        return copy
    }

    @discardableResult
    func addCustomHotkey(_ hotkey: CustomHotkey) -> Bool {
        guard !customStorageCorrupted else {
            lastError = "Custom hotkeys file is corrupted. Resolve or restore it before making changes."
            return false
        }
        guard prepareForWrite() else { return false }
        var next = customHotkeys
        next.append(normalizedCustomHotkey(hotkey))
        return commitCustomHotkeys(next)
    }

    @discardableResult
    func updateCustomHotkey(_ hotkey: CustomHotkey) -> Bool {
        guard !customStorageCorrupted else {
            lastError = "Custom hotkeys file is corrupted. Resolve or restore it before making changes."
            return false
        }
        guard let i = customHotkeys.firstIndex(where: { $0.id == hotkey.id }) else { return false }
        guard prepareForWrite() else { return false }
        var next = customHotkeys
        next[i] = normalizedCustomHotkey(hotkey)
        return commitCustomHotkeys(next)
    }

    @discardableResult
    func deleteCustomHotkey(id: UUID) -> Bool {
        guard !customStorageCorrupted else {
            lastError = "Custom hotkeys file is corrupted. Resolve or restore it before making changes."
            return false
        }
        guard prepareForWrite() else { return false }
        let next = customHotkeys.filter { $0.id != id }
        return commitCustomHotkeys(next)
    }

    @discardableResult
    func upsertCustomHotkeys(_ items: [CustomHotkey]) -> Bool {
        guard !customStorageCorrupted else {
            lastError = "Custom hotkeys file is corrupted. Resolve or restore it before making changes."
            return false
        }
        guard prepareForWrite() else { return false }
        var next = customHotkeys
        for rawItem in items {
            let item = normalizedCustomHotkey(rawItem)
            if let i = next.firstIndex(where: { $0.id == item.id }) {
                next[i] = item
            } else {
                next.append(item)
            }
        }
        return commitCustomHotkeys(next)
    }

    func run(_ action: HotkeyAction, hotkeyID: UUID? = nil) async {
        let result = await ActionRunner.run(action)
        lastActionHotkeyID = hotkeyID
        lastActionMessage = result.success
            ? (result.output.isEmpty ? "✓ \(action.kind.label) succeeded" : "✓ \(result.output)")
            : "✗ \(result.output.isEmpty ? "Action failed" : result.output)"
        if !result.success { ActionRunner.logger.error("Action failed: \(result.output, privacy: .public)") }
    }

    func applyCommittedCustomHotkeys(_ next: [CustomHotkey]) throws {
        try storage.save(next)
        customHotkeys = next
        registerHotkeys()
        recomputeConflicts()
    }

    @discardableResult
    func commitCustomHotkeys(_ next: [CustomHotkey]) -> Bool {
        do {
            try applyCommittedCustomHotkeys(next)
        } catch {
            lastError = "Couldn't save hotkeys: \(error.localizedDescription)"
            return false
        }
        return true
    }

    /// (Re)registers all enabled custom hotkeys with Carbon.
    func registerHotkeys() {
        unregisterHotkeys()
        hotkeyErrors.removeAll()
        guard liveHotkeys, !isShutDown, !customHotkeysPaused, !isRecording else { return }
        let center = HotKeyCenter.shared
        for hotkey in customHotkeys where hotkey.isEnabled {
            guard let combo = hotkey.combo else { continue }
            let action = hotkey.action
            let hotkeyID = hotkey.id
            do {
                let token = try center.register(combo) { [weak self] in
                    Task { await self?.run(action, hotkeyID: hotkeyID) }
                }
                hotkeyTokens.append(token)
                registeredTokenBox.withLock { $0.append(token) }
            } catch {
                hotkeyErrors[hotkey.id] = error.localizedDescription
            }
        }
    }

    // MARK: Backups

    func createBackup(reason: String = "Manual snapshot") {
        do {
            try backupManager.createSnapshot(reason: reason)
            refreshBackups()
        } catch {
            lastError = "Backup failed: \(error.localizedDescription)"
        }
    }

    func restore(_ backup: Backup) async {
        await enqueueAppMenuOperation {
            do {
                try self.backupManager.createSnapshot(
                    reason: "Before restoring \(backup.id)",
                    allowCorruptCustomStorage: self.customStorageCorrupted
                )
                try self.backupManager.restore(backup)
            } catch {
                self.lastError = error.localizedDescription
                self.refreshBackups()
                return
            }
            self.lastError = nil
            self.loadCustomHotkeys()
            self.registerHotkeys()
            self.refreshBackups()
            await self.applySystemChangesAndWait()
            await self.performReloadAppMenus()
        }
    }
}
