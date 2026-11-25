import Foundation

/// Reads and writes app menu shortcuts (NSUserKeyEquivalents), the same data as
/// System Settings → Keyboard → Keyboard Shortcuts → App Shortcuts.
///
/// - Per app:  `defaults write <bundleID> NSUserKeyEquivalents -dict-add "Menu Title" "@~k"`
/// - All apps: same key in NSGlobalDomain.
/// - Nested items use an ESC-separated path: "\u{1b}File\u{1b}Export…".
///
/// System Settings also tracks which domains have custom shortcuts in
/// `com.apple.universalaccess` → `com.apple.custommenu.apps`; we keep that list in sync.
struct AppMenuShortcutsProvider: Sendable {
    static let key = "NSUserKeyEquivalents"
    static let customMenuAppsKey = "com.apple.custommenu.apps"
    static let pathSeparator = "\u{1b}"

    let backend: PreferencesBackend
    /// Domains to inspect in addition to the System Settings list (installed apps, plist names…).
    let candidateDomains: @Sendable () -> [String]

    enum ProviderError: LocalizedError {
        case unencodableCombo
        case emptyTitle
        case invalidTitle
        case protectedDomain(String)

        var errorDescription: String? {
            switch self {
            case .unencodableCombo: "This key can't be used for an app menu shortcut."
            case .emptyTitle: "Enter the exact menu item title."
            case .invalidTitle: "Menu item titles cannot contain line breaks or control characters."
            case .protectedDomain(let domain): "The preference domain '\(domain)' is protected and cannot be accessed."
            }
        }
    }

    static func isTCCProtectedDomain(_ domain: String) -> Bool {
        let trimmed = domain.trimmingCharacters(in: .whitespacesAndNewlines)
        return tccProtectedDomains.contains { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    static func isProtectedDomain(_ domain: String) -> Bool {
        let trimmed = domain.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        if trimmed.caseInsensitiveCompare(PreferenceDomains.universalAccess) == .orderedSame { return true }
        return isTCCProtectedDomain(trimmed)
    }

    // MARK: Read

    func shortcuts(in domain: String) -> [String: String] {
        guard !Self.isProtectedDomain(domain) else { return [:] }
        return backend.value(forKey: Self.key, domain: domain) as? [String: String] ?? [:]
    }

    func registeredDomains() -> [String] {
        let raw = backend.value(forKey: Self.customMenuAppsKey, domain: PreferenceDomains.universalAccess) as? [String] ?? []
        return raw.filter { !Self.isProtectedDomain($0) }
    }

    /// Every domain that currently has at least one NSUserKeyEquivalents entry.
    func domainsWithShortcuts() -> [String] {
        var candidates = Set(candidateDomains())
        candidates.formUnion(registeredDomains())
        candidates.insert(PreferenceDomains.global)
        return candidates
            .filter { !Self.isProtectedDomain($0) && !shortcuts(in: $0).isEmpty }
            .sorted()
    }

    /// Snapshot of all domains → their NSUserKeyEquivalents dictionaries.
    func allShortcuts() -> [String: [String: String]] {
        var result: [String: [String: String]] = [:]
        for domain in domainsWithShortcuts() { result[domain] = shortcuts(in: domain) }
        return result
    }

    func loadEntries(layout: KeyboardLayout, appName: (String) -> String) -> [ShortcutEntry] {
        allShortcuts().flatMap { domain, items in
            items.map { title, value in
                ShortcutEntry(source: .appMenu(domain: domain, menuTitle: title),
                              title: Self.displayTitle(title),
                              category: appName(domain),
                              combo: KeyCombo(userKeyEquivalent: value, layout: layout),
                              isEnabled: true)
            }
        }
        .sorted { ($0.category, $0.title) < ($1.category, $1.title) }
    }

    /// "\u{1b}File\u{1b}Export…" → "File ▸ Export…"
    static func displayTitle(_ raw: String) -> String {
        guard raw.hasPrefix(pathSeparator) else { return raw }
        return raw.split(separator: Character(pathSeparator)).joined(separator: " ▸ ")
    }

    /// Builds the stored title from menu path components. Single component → plain title.
    static func storedTitle(path: [String]) -> String {
        path.count <= 1 ? (path.first ?? "") : pathSeparator + path.joined(separator: pathSeparator)
    }

    /// Converts raw stored title ("\u{1b}File\u{1b}Export…") into editable ">"-delimited form.
    static func editablePath(_ raw: String) -> (text: String, isNested: Bool) {
        guard raw.hasPrefix(pathSeparator) else { return (raw, false) }
        let escaped = raw.split(separator: Character(pathSeparator)).map { part in
            part.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: ">", with: "\\>")
        }
        return (escaped.joined(separator: ">"), true)
    }

    /// Parses user input from the editor into the raw NSUserKeyEquivalents key. Returns "" if empty/invalid.
    static func parseUserInput(_ input: String, useFullPath: Bool) -> String {
        guard useFullPath else {
            return input.trimmingCharacters(in: .whitespaces)
        }
        var parts: [String] = []
        var current = ""
        var iterator = input.makeIterator()
        var sawUnescapedSeparator = false
        while let ch = iterator.next() {
            if ch == "\\" {
                if let next = iterator.next() {
                    if next == ">" || next == "\\" {
                        current.append(next)
                    } else {
                        current.append(ch)
                        current.append(next)
                    }
                } else {
                    current.append(ch)
                }
            } else if ch == ">" {
                sawUnescapedSeparator = true
                let trimmed = current.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { parts.append(trimmed) }
                current = ""
            } else {
                current.append(ch)
            }
        }
        let trimmed = current.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { parts.append(trimmed) }
        guard !parts.isEmpty else { return "" }
        if !sawUnescapedSeparator {
            return parts[0]
        }
        return storedTitle(path: parts)
    }

    private static func isValidMenuTitle(_ title: String) -> Bool {
        let esc = UnicodeScalar(0x1B)!
        let hasValidNestedEsc = title.hasPrefix(pathSeparator)
        for scalar in title.unicodeScalars {
            if CharacterSet.newlines.contains(scalar) {
                return false
            }
            if CharacterSet.controlCharacters.contains(scalar) {
                guard scalar == esc && hasValidNestedEsc else { return false }
            }
        }
        if hasValidNestedEsc {
            let parts = title.split(separator: Character(pathSeparator), omittingEmptySubsequences: false)
            guard parts.count >= 2, parts.dropFirst().allSatisfy({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
                return false
            }
        }
        return true
    }

    // MARK: Write

    func set(menuTitle: String, combo: KeyCombo, domain: String, layout: KeyboardLayout) throws {
        guard !Self.isProtectedDomain(domain) else { throw ProviderError.protectedDomain(domain) }
        guard domain.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0) }) else {
            throw ProviderError.protectedDomain(domain)
        }
        let title = menuTitle.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { throw ProviderError.emptyTitle }
        guard Self.isValidMenuTitle(title) else { throw ProviderError.invalidTitle }
        guard let value = combo.userKeyEquivalent(layout: layout) else { throw ProviderError.unencodableCombo }
        var items = shortcuts(in: domain)
        items[title] = value
        try replace(domain: domain, with: items)
    }

    func remove(menuTitle: String, domain: String) throws {
        guard !Self.isProtectedDomain(domain) else { throw ProviderError.protectedDomain(domain) }
        var items = shortcuts(in: domain)
        items.removeValue(forKey: menuTitle)
        try replace(domain: domain, with: items)
    }

    /// Replaces a domain's whole dictionary. Empty/nil removes the key.
    func replace(domain: String, with items: [String: String]?, syncRegisteredDomains: Bool = true) throws {
        guard !Self.isProtectedDomain(domain) else { throw ProviderError.protectedDomain(domain) }
        let value: [String: String]? = (items?.isEmpty ?? true) ? nil : items
        backend.setValue(value, forKey: Self.key, domain: domain)
        try backend.synchronize(domain: domain)
        if syncRegisteredDomains {
            try updateRegisteredDomains(domain: domain, hasShortcuts: value != nil)
        }
    }

    func setRegisteredDomains(_ domains: [String]) throws {
        let filtered = domains.filter { !Self.isProtectedDomain($0) }
        backend.setValue(filtered.isEmpty ? nil : filtered,
                         forKey: Self.customMenuAppsKey,
                         domain: PreferenceDomains.universalAccess)
        try backend.synchronize(domain: PreferenceDomains.universalAccess)
    }

    private func updateRegisteredDomains(domain: String, hasShortcuts: Bool) throws {
        guard domain != PreferenceDomains.global else { return }
        var list = registeredDomains()
        let contains = list.contains(domain)
        if hasShortcuts && !contains {
            list.append(domain)
        } else if !hasShortcuts && contains {
            list.removeAll { $0 == domain }
        } else {
            return
        }
        backend.setValue(list, forKey: Self.customMenuAppsKey, domain: PreferenceDomains.universalAccess)
        try backend.synchronize(domain: PreferenceDomains.universalAccess)
    }

    // MARK: Default candidate domains

    /// Bundle identifiers whose preference domains are gated behind macOS TCC prompts
    /// (e.g. `kTCCServiceMediaLibrary` for Apple Music) when queried via `cfprefsd`.
    static let tccProtectedDomains: Set<String> = [
        "com.apple.Music",
        "com.apple.iTunes",
        "com.apple.amp.mediasharingd",
        "com.apple.TV",
        "com.apple.podcasts",
        "com.apple.Photos"
    ]

    /// Default additional candidate domains beyond `com.apple.universalaccess` → `com.apple.custommenu.apps`
    /// and `NSGlobalDomain`.
    ///
    /// Returning `[]` here avoids scanning every installed app and `~/Library/Preferences/*.plist`
    /// on launch, which would otherwise query `com.apple.Music` via `CFPreferencesCopyValue` and
    /// trigger an unnecessary macOS Apple Music (`kTCCServiceMediaLibrary`) permission prompt.
    static func defaultCandidateDomains() -> [String] {
        []
    }
}
