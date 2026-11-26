import Foundation

/// Where a shortcut comes from.
enum ShortcutSource: Hashable, Sendable {
    /// System Settings → Keyboard → Shortcuts (com.apple.symbolichotkeys id).
    case system(id: Int)
    /// NSUserKeyEquivalents in `domain` (a bundle id or `PreferenceDomains.global`).
    case appMenu(domain: String, menuTitle: String)
    /// A custom global hotkey owned by this app.
    case custom(UUID)

    var kindName: String {
        switch self {
        case .system: "System"
        case .appMenu: "App Menu"
        case .custom: "Custom"
        }
    }
}

/// A single row in the unified shortcut list.
struct ShortcutEntry: Identifiable, Hashable, Sendable {
    var source: ShortcutSource
    var title: String
    var category: String
    var combo: KeyCombo?
    var isEnabled: Bool
    /// System: the user changed this from the default. App menu / custom: always true.
    var isCustomized: Bool = true
    /// System: the macOS default combo (if known).
    var defaultCombo: KeyCombo? = nil
    /// System: the entry uses an encoding this app can't edit (e.g. type "SAE1.0").
    var isReadOnly: Bool = false

    var id: String {
        switch source {
        case .system(let id): Self.id(forSystem: id)
        case .appMenu(let domain, let title): Self.id(forAppMenu: domain, title: title)
        case .custom(let uuid): Self.id(forCustom: uuid)
        }
    }

    static func id(forSystem id: Int) -> String {
        "system.\(id)"
    }

    static func id(forAppMenu domain: String, title: String) -> String {
        "menu.\(domain).\(title)"
    }

    static func id(forCustom id: UUID) -> String {
        "custom.\(id.uuidString)"
    }

    /// App scope for conflict purposes: nil = global (affects every app).
    var conflictScope: String? {
        if case .appMenu(let domain, _) = source, domain != PreferenceDomains.global { return domain }
        return nil
    }

    /// True if this entry matches the given search query and optional key-combination filter.
    func matches(query: String, comboFilter: KeyCombo? = nil, layout: KeyboardLayout) -> Bool {
        if let comboFilter, combo != comboFilter { return false }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        return title.localizedCaseInsensitiveContains(q)
            || category.localizedCaseInsensitiveContains(q)
            || (combo?.display(layout: layout).localizedCaseInsensitiveContains(q) ?? false)
    }

    /// True if this entry matches the given search query and optional key-combination filter using the active layout.
    @MainActor
    func matches(query: String, comboFilter: KeyCombo? = nil) -> Bool {
        matches(query: query, comboFilter: comboFilter, layout: KeyboardLayout.shared)
    }
}

extension CustomHotkey {
    func makeShortcutEntry() -> ShortcutEntry {
        ShortcutEntry(
            source: .custom(id),
            title: name,
            category: "Custom Hotkeys",
            combo: combo,
            isEnabled: isEnabled
        )
    }
}
