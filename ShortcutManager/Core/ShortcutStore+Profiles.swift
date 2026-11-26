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
            let trimmedDomain = item.domain.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let validDomain = try? MenuShortcutValidator.validateDomain(item.domain) else {
                changes.append(ProfileChange(
                    kind: .skipped,
                    section: trimmedDomain.isEmpty ? "App Menu" : trimmedDomain,
                    title: AppMenuShortcutsProvider.displayTitle(item.menuTitle),
                    from: nil,
                    to: item.keyEquivalent,
                    details: "Protected or invalid domain",
                    warning: "Protected or invalid domain '\(trimmedDomain)' will be skipped."
                ))
                continue
            }

            let validTitle: String
            do {
                validTitle = try MenuShortcutValidator.validateMenuTitle(item.menuTitle)
            } catch MenuShortcutValidator.MenuTitleError.empty {
                let reason = "Empty menu title"
                changes.append(ProfileChange(
                    kind: .skipped,
                    section: InstalledApps.displayName(for: validDomain),
                    title: item.menuTitle.isEmpty ? "(empty)" : AppMenuShortcutsProvider.displayTitle(item.menuTitle),
                    from: nil,
                    to: item.keyEquivalent,
                    details: reason,
                    warning: "\(reason) — entry will be skipped."
                ))
                continue
            } catch {
                let reason = "Invalid menu title"
                changes.append(ProfileChange(
                    kind: .skipped,
                    section: InstalledApps.displayName(for: validDomain),
                    title: AppMenuShortcutsProvider.displayTitle(item.menuTitle),
                    from: nil,
                    to: item.keyEquivalent,
                    details: reason,
                    warning: "\(reason) — entry will be skipped."
                ))
                continue
            }

            guard let parsedCombo = KeyCombo(userKeyEquivalent: item.keyEquivalent, layout: layout) else {
                let reason = "Unsupported key equivalent '\(item.keyEquivalent)'"
                changes.append(ProfileChange(
                    kind: .skipped,
                    section: InstalledApps.displayName(for: validDomain),
                    title: AppMenuShortcutsProvider.displayTitle(validTitle),
                    from: nil,
                    to: item.keyEquivalent,
                    details: reason,
                    warning: "\(reason) — entry will be skipped."
                ))
                continue
            }

            let existing = appMenus.shortcuts(in: validDomain)[validTitle]
            let to = parsedCombo.display(layout: layout)
            let from = existing.map { KeyCombo(userKeyEquivalent: $0, layout: layout)?.display(layout: layout) ?? $0 }
            let kind: ProfileChange.Kind = existing == nil ? .add : (existing == item.keyEquivalent ? .unchanged : .change)
            changes.append(ProfileChange(
                kind: kind,
                section: InstalledApps.displayName(for: validDomain),
                title: AppMenuShortcutsProvider.displayTitle(validTitle),
                from: from,
                to: to
            ))
        }

        for rawItem in profile.custom ?? [] {
            let item = normalizedCustomHotkey(rawItem)
            let existing = customHotkeys.first { $0.id == item.id }
            let isCollision = existing.map { $0.name != item.name || $0.action != item.action } ?? false

            let kind: ProfileChange.Kind
            let from: String?
            if isCollision {
                kind = .add
                from = nil
            } else {
                kind = existing == nil ? .add : (existing == item ? .unchanged : .change)
                from = existing.map { format($0.combo, $0.isEnabled) }
            }

            var warnings: [String] = []
            if let existing, isCollision {
                warnings.append("UUID collision with existing hotkey \"\(existing.name)\" — will import with a new ID instead of overwriting.")
            }
            if item.action.isMultiLine {
                warnings.append("Contains multi-line script/action text.")
            }
            if item.action.kind == .openURL && !HotkeyAction.isWebURL(item.action.value) {
                warnings.append("Opens a local file or non-HTTP(S) URL.")
            } else if item.action.isExecutableScript {
                warnings.append("Executes \(item.action.kind.label).")
            }

            changes.append(ProfileChange(
                kind: kind,
                section: "Custom",
                title: item.name,
                from: from,
                to: format(item.combo, item.isEnabled),
                details: item.action.summary,
                fullDetails: item.action.fullDetails,
                warning: warnings.isEmpty ? nil : warnings.joined(separator: " "),
                hasUUIDCollision: isCollision
            ))
        }

        return changes
    }

    @discardableResult
    func applyImport(_ profile: ShortcutProfile, disableExecutableScripts: Bool = false) async -> Bool {
        await enqueueAppMenuOperation {
            await self.performApplyImport(profile, disableExecutableScripts: disableExecutableScripts)
        }
    }

    private func performApplyImport(_ profile: ShortcutProfile, disableExecutableScripts: Bool) async -> Bool {
        guard !customStorageCorrupted else {
            lastError = "Custom hotkeys file is corrupted. Resolve or restore it before importing."
            return false
        }
        let writePrep = prepareForWriteWithStatus()
        guard writePrep.succeeded else { return false }

        if !writePrep.createdInitialBackup {
            do {
                _ = try backupManager.createSnapshot(reason: "Before profile import")
            } catch {
                lastError = "Couldn't create a safety backup, import cancelled."
                return false
            }
            refreshBackups()
        }

        let layout = KeyboardLayout.shared
        var skippedMessages: [String] = []

        let previousSymbolic = symbolic.backend.value(forKey: SymbolicHotKeysProvider.key, domain: symbolic.domain) as? [String: Any]
        let previousAppMenus = appMenus.allShortcuts()
        let previousRegisteredDomains = appMenus.backend.value(
            forKey: AppMenuShortcutsProvider.customMenuAppsKey,
            domain: PreferenceDomains.universalAccess
        ) as? [String]
        let previousCustomHotkeys = customHotkeys

        do {
            if let sys = profile.system, !sys.isEmpty {
                try symbolic.setShortcuts(sys.map { ($0.id, $0.combo, $0.enabled) }, layout: layout)
            }

            for (domain, items) in Dictionary(grouping: profile.appMenus ?? [], by: \.domain) {
                guard let validDomain = try? MenuShortcutValidator.validateDomain(domain) else {
                    skippedMessages.append("Skipped protected or invalid domain '\(domain)'.")
                    continue
                }
                var dict = appMenus.shortcuts(in: validDomain)
                var didChange = false
                for item in items {
                    guard let title = try? MenuShortcutValidator.validateMenuTitle(item.menuTitle),
                          KeyCombo(userKeyEquivalent: item.keyEquivalent, layout: layout) != nil else {
                        skippedMessages.append("Skipped invalid menu shortcut '\(item.menuTitle)' in \(validDomain).")
                        continue
                    }
                    dict[title] = item.keyEquivalent
                    didChange = true
                }
                if didChange {
                    try appMenus.replace(domain: validDomain, with: dict)
                }
            }

            if let custom = profile.custom {
                var usedIDs = Set(customHotkeys.map(\.id))
                var nextCustom = customHotkeys

                for rawItem in custom {
                    var item = normalizedCustomHotkey(rawItem)
                    if disableExecutableScripts && item.action.isExecutableScript {
                        item.isEnabled = false
                    }
                    if let idx = nextCustom.firstIndex(where: { $0.id == item.id }) {
                        let existing = nextCustom[idx]
                        if existing.name == item.name && existing.action == item.action {
                            nextCustom[idx] = item
                        } else {
                            var newID = UUID()
                            while usedIDs.contains(newID) { newID = UUID() }
                            item.id = newID
                            usedIDs.insert(newID)
                            nextCustom.append(item)
                        }
                    } else {
                        usedIDs.insert(item.id)
                        nextCustom.append(item)
                    }
                }
                try applyCommittedCustomHotkeys(nextCustom)
            }
        } catch {
            try? symbolic.replaceAll(previousSymbolic)
            let affectedDomains = Set(previousAppMenus.keys)
                .union((profile.appMenus ?? []).compactMap { try? MenuShortcutValidator.validateDomain($0.domain) })
            for domain in affectedDomains {
                try? appMenus.replace(domain: domain, with: previousAppMenus[domain], syncRegisteredDomains: false)
            }
            appMenus.backend.setValue(previousRegisteredDomains,
                                      forKey: AppMenuShortcutsProvider.customMenuAppsKey,
                                      domain: PreferenceDomains.universalAccess)
            try? appMenus.backend.synchronize(domain: PreferenceDomains.universalAccess)
            if customHotkeys != previousCustomHotkeys {
                try? applyCommittedCustomHotkeys(previousCustomHotkeys)
            }
            registerHotkeys()
            reloadSystem()
            await performReloadAppMenus()
            lastError = "Profile import failed and was rolled back: \(error.localizedDescription)"
            return false
        }

        lastImportWarnings = skippedMessages
        if profile.system?.isEmpty == false {
            await applySystemChangesAndWait()
        }
        await performReloadAppMenus()
        return true
    }
}
