import Foundation

/// Pure planning logic for previewing and applying portable `ShortcutProfile` imports.
enum ProfileImportPlanner {
    struct ImportPlan: Sendable {
        let systemUpdates: [(id: Int, combo: KeyCombo?, enabled: Bool)]
        let appMenuDomains: [(domain: String, items: [String: String])]
        let validAppMenuDomains: Set<String>
        let nextCustomHotkeys: [CustomHotkey]?
        let skippedMessages: [String]
    }

    static func normalizedCustomHotkey(_ hotkey: CustomHotkey) -> CustomHotkey {
        var copy = hotkey
        copy.combo?.modifiers.remove(.function)
        copy.combo?.modifiers.remove(.numericPad)
        return copy
    }

    static func preview(
        _ profile: ShortcutProfile,
        systemEntries: [ShortcutEntry],
        existingAppMenuShortcuts: (String) -> [String: String],
        customHotkeys: [CustomHotkey],
        layout: KeyboardLayout
    ) -> [ProfileChange] {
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
            changes.append(previewAppMenuItem(item, existingShortcuts: existingAppMenuShortcuts, layout: layout))
        }

        for rawItem in profile.custom ?? [] {
            changes.append(previewCustomItem(rawItem, existingCustomHotkeys: customHotkeys, format: format))
        }

        return changes
    }

    static func plan(
        _ profile: ShortcutProfile,
        existingAppMenuShortcuts: (String) -> [String: String],
        existingCustomHotkeys: [CustomHotkey],
        disableExecutableScripts: Bool,
        layout: KeyboardLayout
    ) -> ImportPlan {
        let systemUpdates = (profile.system ?? []).map { ($0.id, $0.combo, $0.enabled) }

        var skippedMessages: [String] = []
        var appMenuDomains: [(domain: String, items: [String: String])] = []
        var validDomains: Set<String> = []

        let grouped = Dictionary(grouping: profile.appMenus ?? []) { item in
            (try? MenuShortcutValidator.validateDomain(item.domain)) ?? item.domain
        }
        for domain in grouped.keys.sorted() {
            guard let items = grouped[domain] else { continue }
            guard let validDomain = try? MenuShortcutValidator.validateDomain(domain) else {
                skippedMessages.append("Skipped protected or invalid domain '\(domain)'.")
                continue
            }
            validDomains.insert(validDomain)
            var dict = existingAppMenuShortcuts(validDomain)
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
                appMenuDomains.append((domain: validDomain, items: dict))
            }
        }

        let nextCustomHotkeys: [CustomHotkey]?
        if let custom = profile.custom {
            var usedIDs = Set(existingCustomHotkeys.map(\.id))
            var nextCustom = existingCustomHotkeys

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
            nextCustomHotkeys = nextCustom
        } else {
            nextCustomHotkeys = nil
        }

        return ImportPlan(
            systemUpdates: systemUpdates,
            appMenuDomains: appMenuDomains,
            validAppMenuDomains: validDomains,
            nextCustomHotkeys: nextCustomHotkeys,
            skippedMessages: skippedMessages
        )
    }

    // MARK: Preview helpers

    private static func previewAppMenuItem(
        _ item: ShortcutProfile.AppMenuItem,
        existingShortcuts: (String) -> [String: String],
        layout: KeyboardLayout
    ) -> ProfileChange {
        let trimmedDomain = item.domain.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let validDomain = try? MenuShortcutValidator.validateDomain(item.domain) else {
            return ProfileChange(
                kind: .skipped,
                section: trimmedDomain.isEmpty ? "App Menu" : trimmedDomain,
                title: AppMenuShortcutsProvider.displayTitle(item.menuTitle),
                from: nil,
                to: item.keyEquivalent,
                details: "Protected or invalid domain",
                warning: "Protected or invalid domain '\(trimmedDomain)' will be skipped."
            )
        }

        let validTitle: String
        do {
            validTitle = try MenuShortcutValidator.validateMenuTitle(item.menuTitle)
        } catch MenuShortcutValidator.MenuTitleError.empty {
            let reason = "Empty menu title"
            return ProfileChange(
                kind: .skipped,
                section: InstalledApps.displayName(for: validDomain),
                title: item.menuTitle.isEmpty ? "(empty)" : AppMenuShortcutsProvider.displayTitle(item.menuTitle),
                from: nil,
                to: item.keyEquivalent,
                details: reason,
                warning: "\(reason) — entry will be skipped."
            )
        } catch {
            let reason = "Invalid menu title"
            return ProfileChange(
                kind: .skipped,
                section: InstalledApps.displayName(for: validDomain),
                title: AppMenuShortcutsProvider.displayTitle(item.menuTitle),
                from: nil,
                to: item.keyEquivalent,
                details: reason,
                warning: "\(reason) — entry will be skipped."
            )
        }

        guard let parsedCombo = KeyCombo(userKeyEquivalent: item.keyEquivalent, layout: layout) else {
            let reason = "Unsupported key equivalent '\(item.keyEquivalent)'"
            return ProfileChange(
                kind: .skipped,
                section: InstalledApps.displayName(for: validDomain),
                title: AppMenuShortcutsProvider.displayTitle(validTitle),
                from: nil,
                to: item.keyEquivalent,
                details: reason,
                warning: "\(reason) — entry will be skipped."
            )
        }

        let existing = existingShortcuts(validDomain)[validTitle]
        let to = parsedCombo.display(layout: layout)
        let from = existing.map { KeyCombo(userKeyEquivalent: $0, layout: layout)?.display(layout: layout) ?? $0 }
        let kind: ProfileChange.Kind = existing == nil ? .add : (existing == item.keyEquivalent ? .unchanged : .change)
        return ProfileChange(
            kind: kind,
            section: InstalledApps.displayName(for: validDomain),
            title: AppMenuShortcutsProvider.displayTitle(validTitle),
            from: from,
            to: to
        )
    }

    private static func previewCustomItem(
        _ rawItem: CustomHotkey,
        existingCustomHotkeys: [CustomHotkey],
        format: (KeyCombo?, Bool) -> String
    ) -> ProfileChange {
        let item = normalizedCustomHotkey(rawItem)
        let existing = existingCustomHotkeys.first { $0.id == item.id }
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

        return ProfileChange(
            kind: kind,
            section: "Custom",
            title: item.name,
            from: from,
            to: format(item.combo, item.isEnabled),
            details: item.action.summary,
            fullDetails: item.action.fullDetails,
            warning: warnings.isEmpty ? nil : warnings.joined(separator: " "),
            hasUUIDCollision: isCollision
        )
    }
}
