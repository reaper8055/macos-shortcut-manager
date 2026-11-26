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
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        if title.localizedCaseInsensitiveContains(q) || category.localizedCaseInsensitiveContains(q) {
            return true
        }
        guard let combo else { return false }
        if combo.display(layout: layout).localizedCaseInsensitiveContains(q) {
            return true
        }
        return Self.combo(combo, matchesSearchQuery: q, layout: layout)
    }

    private static func combo(_ combo: KeyCombo, matchesSearchQuery query: String, layout: KeyboardLayout) -> Bool {
        let stripped = String(query.unicodeScalars.filter { $0.value != 0xFE0E && $0.value != 0xFE0F })
        let tokens = tokenizeSearchQuery(stripped)
        guard !tokens.isEmpty else { return false }

        var queriedModifiers: Modifiers = []
        var keyTokens: [String] = []
        for (index, token) in tokens.enumerated() {
            if token == "+" && index > 0 && index < tokens.count - 1 {
                continue
            }
            if let modifier = SpecialKeys.modifierSearchTerms[token] {
                queriedModifiers.insert(modifier)
            } else {
                keyTokens.append(token)
            }
        }

        if keyTokens.isEmpty {
            guard !queriedModifiers.isEmpty else { return false }
            return combo.modifiers.isSuperset(of: queriedModifiers)
        }

        let keyPhrase = keyTokens.joined(separator: " ")
        if let special = SpecialKeys.byKeyCode[combo.keyCode] {
            let matchesSpecial = special.label.lowercased() == keyPhrase
                || special.searchTerms.contains(keyPhrase)
            guard matchesSpecial else { return false }
            guard !queriedModifiers.isEmpty else { return true }
            var expectedMods = queriedModifiers
            if special.impliesFunction { expectedMods.remove(.function) }
            if special.impliesNumericPad { expectedMods.remove(.numericPad) }
            return combo.modifiers.subtracting([.numericPad]) == expectedMods
        }

        guard keyPhrase.count == 1 else { return false }
        if let unshifted = layout.character(for: combo.keyCode)?.lowercased(), unshifted == keyPhrase {
            guard !queriedModifiers.isEmpty else { return true }
            return combo.modifiers.subtracting([.numericPad]) == queriedModifiers
        }
        if let shifted = layout.shiftedCharsByKeyCode[combo.keyCode]?.lowercased(), shifted == keyPhrase {
            guard !queriedModifiers.isEmpty else { return combo.modifiers.contains(.shift) }
            var expectedMods = queriedModifiers
            expectedMods.insert(.shift)
            return combo.modifiers.subtracting([.numericPad]) == expectedMods
        }
        return false
    }

    private static func tokenizeSearchQuery(_ query: String) -> [String] {
        var tokens: [String] = []
        for rawChunk in query.split(whereSeparator: \.isWhitespace) {
            let chunk = String(rawChunk)
            var buffer = ""
            var index = chunk.startIndex
            while index < chunk.endIndex {
                let ch = chunk[index]
                let next = chunk.index(after: index)
                if SpecialKeys.modifierSymbolCharacters.contains(ch)
                    || SpecialKeys.specialSymbolCharacters.contains(ch) {
                    if !buffer.isEmpty {
                        tokens.append(buffer.lowercased())
                        buffer.removeAll(keepingCapacity: true)
                    }
                    tokens.append(String(ch))
                } else if (ch == "+" || ch == "-") && index > chunk.startIndex && next < chunk.endIndex {
                    if !buffer.isEmpty {
                        tokens.append(buffer.lowercased())
                        buffer.removeAll(keepingCapacity: true)
                    }
                } else {
                    buffer.append(ch)
                }
                index = next
            }
            if !buffer.isEmpty {
                tokens.append(buffer.lowercased())
            }
        }
        return tokens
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
