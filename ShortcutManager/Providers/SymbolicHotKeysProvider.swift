import Foundation

/// Reads and writes System Settings → Keyboard → Shortcuts (com.apple.symbolichotkeys).
///
/// Storage format:
/// ```
/// AppleSymbolicHotKeys = {
///   "<id>" = { enabled = 1; value = { type = standard; parameters = (ascii, keyCode, modifierMask); }; };
/// }
/// ```
/// An id that is absent from the dictionary uses the macOS default.
struct SymbolicHotKeysProvider: Sendable {
    static let key = "AppleSymbolicHotKeys"
    let backend: PreferencesBackend
    var domain: String = PreferenceDomains.symbolicHotKeys

    // MARK: Read

    func rawHotKeysIfPresent() -> [String: Any]? {
        backend.value(forKey: Self.key, domain: domain) as? [String: Any]
    }

    func rawHotKeys() -> [String: Any] {
        rawHotKeysIfPresent() ?? [:]
    }

    func loadEntries() -> [ShortcutEntry] {
        Self.decodeEntries(from: rawHotKeysIfPresent())
    }

    static func decodeEntries(from raw: [String: Any]?) -> [ShortcutEntry] {
        let rawDict = raw ?? [:]
        var ids = Set(SymbolicHotKeysCatalog.all.map(\.id))
        for k in rawDict.keys { if let id = Int(k) { ids.insert(id) } }

        return ids.sorted().map { id in
            let info = SymbolicHotKeysCatalog.byID[id]
            let stored = rawDict[String(id)] as? [String: Any]
            var entry = ShortcutEntry(
                source: .system(id: id),
                title: SymbolicHotKeysCatalog.name(for: id),
                category: SymbolicHotKeysCatalog.category(for: id),
                combo: info?.defaultCombo,
                isEnabled: (stored?["enabled"] as? Bool)
                    ?? (stored?["enabled"] as? NSNumber)?.boolValue
                    ?? (info?.defaultEnabled ?? false),
                isCustomized: stored != nil,
                defaultCombo: info?.defaultCombo
            )
            if let value = stored?["value"] as? [String: Any] {
                if (value["type"] as? String) == "standard", let params = Self.intArray(value["parameters"]) {
                    entry.combo = KeyCombo(symbolicParameters: params)
                } else {
                    entry.combo = nil
                    entry.isReadOnly = true
                }
            }
            return entry
        }
    }

    // MARK: Write

    /// Sets the key combo (nil = no key) and enabled state for `id`.
    func setShortcut(id: Int, combo: KeyCombo?, enabled: Bool, layout: KeyboardLayout) throws {
        try setShortcuts([(id: id, combo: combo, enabled: enabled)], layout: layout)
    }

    /// Sets key combos and enabled states in a single batched write & synchronize.
    func setShortcuts(_ updates: [(id: Int, combo: KeyCombo?, enabled: Bool)], layout: KeyboardLayout) throws {
        guard !updates.isEmpty else { return }
        var all = rawHotKeys()
        for update in updates {
            var item = all[String(update.id)] as? [String: Any] ?? [:]
            item["enabled"] = update.enabled
            let params = update.combo?.symbolicParameters(layout: layout) ?? [KeyCombo.noKey, KeyCombo.noKey, 0]
            item["value"] = ["type": "standard", "parameters": params] as [String: Any]
            all[String(update.id)] = item
        }
        try write(all)
    }

    /// Toggles enabled without touching the key (keeps unknown value types intact).
    func setEnabled(id: Int, enabled: Bool) throws {
        var all = rawHotKeys()
        var item = all[String(id)] as? [String: Any] ?? [:]
        item["enabled"] = enabled
        if item["value"] == nil, let defaultParams = SymbolicHotKeysCatalog.byID[id]?.defaultParameters {
            item["value"] = ["type": "standard", "parameters": defaultParams] as [String: Any]
        }
        all[String(id)] = item
        try write(all)
    }

    /// Removes the override so macOS uses its default.
    func resetToDefault(id: Int) throws {
        var all = rawHotKeys()
        all.removeValue(forKey: String(id))
        try write(all)
    }

    /// Replaces the whole dictionary (used by backup restore / profile import). nil removes the key entirely.
    func replaceAll(_ dict: [String: Any]?) throws {
        backend.setValue(dict, forKey: Self.key, domain: domain)
        try backend.synchronize(domain: domain)
    }

    private func write(_ all: [String: Any]) throws {
        backend.setValue(all, forKey: Self.key, domain: domain)
        try backend.synchronize(domain: domain)
    }

    static func intArray(_ value: Any?) -> [Int]? {
        if let ints = value as? [Int] { return ints }
        if let nums = value as? [NSNumber] { return nums.map(\.intValue) }
        return nil
    }
}
