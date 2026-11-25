import Foundation

extension ShortcutStore {
    func makeProfile(includeSystem: Bool, includeAppMenus: Bool, includeCustom: Bool) -> ShortcutProfile {
        var profile = ShortcutProfile()
        if includeSystem {
            profile.system = systemEntries.compactMap { entry in
                guard entry.isCustomized, !entry.isReadOnly, case .system(let id) = entry.source else { return nil }
                return .init(id: id, name: entry.title, enabled: entry.isEnabled, combo: entry.combo)
            }
        }
        if includeAppMenus {
            profile.appMenus = appMenus.allShortcuts().flatMap { domain, items in
                items.map { ShortcutProfile.AppMenuItem(domain: domain, menuTitle: $0.key, keyEquivalent: $0.value) }
            }
            .sorted { ($0.domain, $0.menuTitle) < ($1.domain, $1.menuTitle) }
        }
        if includeCustom {
            profile.custom = customHotkeys
        }
        return profile
    }

    func previewImport(_ profile: ShortcutProfile) -> [ProfileChange] {
        let layout = KeyboardLayout.shared
        var changes: [ProfileChange] = []

        func format(_ combo: KeyCombo?, _ enabled: Bool = true) -> String {
            (combo?.display(layout: layout) ?? "None") + (enabled ? "" : " (off)")
        }

        for item in profile.system ?? [] {
            let current = systemEntries.first { $0.source == .system(id: item.id) }
            let to = format(item.combo, item.enabled)
            let from = current.map { format($0.combo, $0.isEnabled) }
            changes.append(ProfileChange(
                kind: from == to ? .unchanged : .change,
                section: "System",
                title: item.name ?? SymbolicHotKeysCatalog.name(for: item.id),
                from: from,
                to: to
            ))
        }

        for item in profile.appMenus ?? [] {
            let existing = appMenus.shortcuts(in: item.domain)[item.menuTitle]
            let to = KeyCombo(userKeyEquivalent: item.keyEquivalent, layout: layout)?.display(layout: layout) ?? item.keyEquivalent
            let from = existing.map { KeyCombo(userKeyEquivalent: $0, layout: layout)?.display(layout: layout) ?? $0 }
            let kind: ProfileChange.Kind = existing == nil ? .add : (existing == item.keyEquivalent ? .unchanged : .change)
            changes.append(ProfileChange(
                kind: kind,
                section: InstalledApps.displayName(for: item.domain),
                title: AppMenuShortcutsProvider.displayTitle(item.menuTitle),
                from: from,
                to: to
            ))
        }

        for item in profile.custom ?? [] {
            let existing = customHotkeys.first { $0.id == item.id }
            let kind: ProfileChange.Kind = existing == nil ? .add : (existing == item ? .unchanged : .change)
            changes.append(ProfileChange(
                kind: kind,
                section: "Custom",
                title: item.name,
                from: existing.map { format($0.combo, $0.isEnabled) },
                to: format(item.combo, item.isEnabled),
                details: item.action.summary
            ))
        }

        return changes
    }

    func applyImport(_ profile: ShortcutProfile, disableExecutableScripts: Bool = false) async {
        guard prepareForWrite() else { return }
        do {
            try backupManager.createSnapshot(reason: "Before profile import")
        } catch {
            lastError = "Couldn't create a safety backup, import cancelled."
            return
        }
        refreshBackups()

        let layout = KeyboardLayout.shared
        if let sys = profile.system, !sys.isEmpty {
            symbolic.setShortcuts(sys.map { ($0.id, $0.combo, $0.enabled) }, layout: layout)
        }
        for (domain, items) in Dictionary(grouping: profile.appMenus ?? [], by: \.domain) {
            var dict = appMenus.shortcuts(in: domain)
            var didChange = false
            for item in items {
                let title = item.menuTitle.trimmingCharacters(in: .whitespaces)
                guard !title.isEmpty, KeyCombo(userKeyEquivalent: item.keyEquivalent, layout: layout) != nil else {
                    continue
                }
                dict[title] = item.keyEquivalent
                didChange = true
            }
            if didChange {
                appMenus.replace(domain: domain, with: dict)
            }
        }
        if let custom = profile.custom {
            let sanitized = custom.map { item -> CustomHotkey in
                guard disableExecutableScripts && item.action.isExecutableScript else { return item }
                var copy = item
                copy.isEnabled = false
                return copy
            }
            upsertCustomHotkeys(sanitized)
        }
        if profile.system?.isEmpty == false {
            applySystemChanges()
        }
        await reloadAppMenus()
    }
}
