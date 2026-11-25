import AppKit
import Observation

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
    var lastActionMessage: String?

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
    private var appMenuReloadGeneration: UInt64 = 0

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

    // MARK: Loading

    func start() {
        loadCustomHotkeys()
        reloadSystem()
        registerHotkeys()
        refreshBackups()
        Task { await reloadAppMenus() }
        Task.detached(priority: .utility) {
            let apps = InstalledApps.scan()
            await MainActor.run { self.installedApps = apps }
        }
    }

    func reloadAll() async {
        reloadSystem()
        loadCustomHotkeys()
        registerHotkeys()
        refreshBackups()
        await reloadAppMenus()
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

    func reloadAppMenus() async {
        appMenuReloadGeneration &+= 1
        let generation = appMenuReloadGeneration
        isLoadingAppMenus = true
        let provider = appMenus
        let layout = KeyboardLayout.shared
        let entries = await Task.detached(priority: .userInitiated) {
            provider.loadEntries(layout: layout, appName: InstalledApps.displayName(for:))
        }.value
        guard generation == appMenuReloadGeneration else { return }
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
        do {
            if try backupManager.ensureInitialBackup() != nil { refreshBackups() }
            return true
        } catch {
            lastError = "Couldn't create a safety backup, so no changes were made.\n\(error.localizedDescription)"
            return false
        }
    }

    func applySystemChanges() {
        reloadSystem()
        Task {
            let ok = await activateSettings()
            if !ok { needsLogout = true }
        }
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
        let trimmedTitle = menuTitle.trimmingCharacters(in: .whitespaces)
        guard prepareForWrite() else { return false }
        do {
            try appMenus.set(menuTitle: trimmedTitle, combo: combo, domain: domain, layout: KeyboardLayout.shared)
            if let oldTitle, oldTitle != trimmedTitle {
                try appMenus.remove(menuTitle: oldTitle, domain: domain)
            }
        } catch {
            lastError = error.localizedDescription
            await reloadAppMenus()
            return false
        }
        await reloadAppMenus()
        return true
    }

    @discardableResult
    func removeAppMenuShortcut(domain: String, menuTitle: String) async -> Bool {
        guard prepareForWrite() else { return false }
        do {
            try appMenus.remove(menuTitle: menuTitle, domain: domain)
        } catch {
            lastError = error.localizedDescription
            await reloadAppMenus()
            return false
        }
        await reloadAppMenus()
        return true
    }

    // MARK: Custom hotkeys

    func normalizedCustomHotkey(_ hotkey: CustomHotkey) -> CustomHotkey {
        var copy = hotkey
        copy.combo?.modifiers.remove(.function)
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

    func run(_ action: HotkeyAction) async {
        let result = await ActionRunner.run(action)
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
        guard liveHotkeys else { return }
        let center = HotKeyCenter.shared
        hotkeyTokens.forEach(center.unregister)
        hotkeyTokens.removeAll()
        hotkeyErrors.removeAll()
        guard !customHotkeysPaused, !isRecording else { return }
        for hotkey in customHotkeys where hotkey.isEnabled {
            guard let combo = hotkey.combo else { continue }
            let action = hotkey.action
            do {
                let token = try center.register(combo) { [weak self] in
                    Task { await self?.run(action) }
                }
                hotkeyTokens.append(token)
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
        do {
            try backupManager.createSnapshot(reason: "Before restoring \(backup.id)")
            try backupManager.restore(backup)
        } catch {
            lastError = error.localizedDescription
            refreshBackups()
            return
        }
        loadCustomHotkeys()
        registerHotkeys()
        refreshBackups()
        applySystemChanges()
        await reloadAppMenus()
    }
}
