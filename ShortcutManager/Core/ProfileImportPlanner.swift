import Foundation

/// Pure planning logic for previewing and applying portable `ShortcutProfile` imports.
enum ProfileImportPlanner {
    struct ImportPlan: Sendable {
        let systemUpdates: [(id: Int, combo: KeyCombo?, enabled: Bool)]
        let appMenuDomains: [(domain: String, items: [String: String])]
        let validAppMenuDomains: Set<String>
        let nextCustomHotkeys: [CustomHotkey]?
        let disabledByGuardIDs: [UUID]
        let skippedMessages: [String]
        let appliedCount: Int

        var hasChanges: Bool {
            !systemUpdates.isEmpty || !appMenuDomains.isEmpty || nextCustomHotkeys != nil
        }
    }

    private struct Resolution {
        let changes: [ProfileChange]
        let plan: ImportPlan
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
        policy: ScriptImportPolicy = .default,
        layout: KeyboardLayout,
        validateOpenURL: (String) -> ActionRunner.URLValidationResult = ActionRunner.validateOpenURL,
        isAppInstalled: ((String) -> Bool)? = nil
    ) -> [ProfileChange] {
        resolve(
            profile,
            systemEntries: systemEntries,
            existingAppMenuShortcuts: existingAppMenuShortcuts,
            existingCustomHotkeys: customHotkeys,
            policy: policy,
            layout: layout,
            validateOpenURL: validateOpenURL,
            isAppInstalled: isAppInstalled
        ).changes
    }

    static func plan(
        _ profile: ShortcutProfile,
        systemEntries: [ShortcutEntry] = [],
        existingAppMenuShortcuts: (String) -> [String: String],
        existingCustomHotkeys: [CustomHotkey],
        policy: ScriptImportPolicy = .default,
        layout: KeyboardLayout,
        validateOpenURL: (String) -> ActionRunner.URLValidationResult = ActionRunner.validateOpenURL,
        isAppInstalled: ((String) -> Bool)? = nil
    ) -> ImportPlan {
        resolve(
            profile,
            systemEntries: systemEntries,
            existingAppMenuShortcuts: existingAppMenuShortcuts,
            existingCustomHotkeys: existingCustomHotkeys,
            policy: policy,
            layout: layout,
            validateOpenURL: validateOpenURL,
            isAppInstalled: isAppInstalled
        ).plan
    }

    // MARK: Unified Resolver

    private static func resolve(
        _ profile: ShortcutProfile,
        systemEntries: [ShortcutEntry],
        existingAppMenuShortcuts: (String) -> [String: String],
        existingCustomHotkeys: [CustomHotkey],
        policy: ScriptImportPolicy,
        layout: KeyboardLayout,
        validateOpenURL: (String) -> ActionRunner.URLValidationResult,
        isAppInstalled: ((String) -> Bool)?
    ) -> Resolution {
        var changes: [ProfileChange] = []
        var systemUpdates: [(id: Int, combo: KeyCombo?, enabled: Bool)] = []
        var skippedMessages: [String] = []
        var appliedCount = 0

        func format(_ combo: KeyCombo?, _ enabled: Bool = true) -> String {
            (combo?.display(layout: layout) ?? "None") + (enabled ? "" : " (off)")
        }

        for item in profile.system ?? [] {
            let current = systemEntries.first { $0.source == .system(id: item.id) }
            let to = format(item.combo, item.enabled)
            let from = current.map { format($0.combo, $0.isEnabled) }
            let isSame = from == to
            let isUnchangedInStore = !systemEntries.isEmpty && isSame
            changes.append(ProfileChange(
                kind: isSame ? .unchanged : .change,
                section: "System",
                title: item.name ?? SymbolicHotKeysCatalog.name(for: item.id),
                from: from,
                to: to
            ))
            if !isUnchangedInStore {
                systemUpdates.append((item.id, item.combo, item.enabled))
                appliedCount += 1
            }
        }

        var domainDicts: [String: [String: String]] = [:]
        var originalDomainDicts: [String: [String: String]] = [:]
        var validDomains: Set<String> = []

        for item in profile.appMenus ?? [] {
            let trimmedDomain = item.domain.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let validDomain = try? MenuShortcutValidator.validateDomain(item.domain) else {
                skippedMessages.append("Skipped protected or invalid domain '\(trimmedDomain)'.")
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
                skippedMessages.append("Skipped invalid menu shortcut '\(item.menuTitle)' in \(validDomain).")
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
                skippedMessages.append("Skipped invalid menu shortcut '\(item.menuTitle)' in \(validDomain).")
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
                skippedMessages.append("Skipped invalid menu shortcut '\(item.menuTitle)' in \(validDomain).")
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

            if domainDicts[validDomain] == nil {
                let initial = existingAppMenuShortcuts(validDomain)
                originalDomainDicts[validDomain] = initial
                domainDicts[validDomain] = initial
            }
            var dict = domainDicts[validDomain] ?? [:]
            let existing = dict[validTitle]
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
            if dict[validTitle] != item.keyEquivalent {
                dict[validTitle] = item.keyEquivalent
                domainDicts[validDomain] = dict
                validDomains.insert(validDomain)
                appliedCount += 1
            }
        }

        var appMenuDomains: [(domain: String, items: [String: String])] = []
        for domain in domainDicts.keys.sorted() {
            if let dict = domainDicts[domain], dict != originalDomainDicts[domain] {
                appMenuDomains.append((domain: domain, items: dict))
            }
        }

        var nextCustomHotkeys: [CustomHotkey]? = nil
        var disabledByGuardIDs: [UUID] = []

        if let custom = profile.custom {
            var workingHotkeys = existingCustomHotkeys
            var usedIDs = Set(existingCustomHotkeys.map(\.id))
            var didChangeCustom = false

            for rawItem in custom {
                var item = normalizedCustomHotkey(rawItem)
                let risk = item.action.importRisk(validateOpenURL: validateOpenURL)
                let isMultiLine = item.action.isMultiLine
                let details = item.action.kind == .launchApp
                    ? item.action.displaySummary(appName: InstalledApps.displayName(for:))
                    : item.action.summary
                let fullDetails = item.action.kind == .launchApp
                    ? item.action.displayFullDetails(appName: InstalledApps.displayName(for:))
                    : item.action.fullDetails

                var advisoryNote: String? = nil
                if item.action.kind == .launchApp, !risk.isBlocked {
                    let bundleID = item.action.value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if isAppInstalled?(bundleID) == false {
                        advisoryNote = "Not installed on this Mac"
                    }
                }

                func buildWarning(existingCollisionName: String?) -> String? {
                    var parts: [String] = []
                    if let existingCollisionName {
                        parts.append("UUID collision with existing hotkey \"\(existingCollisionName)\" — will import with a new ID instead of overwriting.")
                    }
                    if isMultiLine {
                        parts.append("Contains multi-line script/action text.")
                    }
                    switch risk {
                    case .blocked(let reason):
                        parts.append("Blocked: \(reason)")
                    case .executable:
                        parts.append("Executes \(item.action.kind.label).")
                    case .localFile:
                        parts.append("Opens a local file or folder.")
                    case .safe:
                        break
                    }
                    return parts.isEmpty ? nil : parts.joined(separator: " ")
                }

                if case .blocked(let reason) = risk {
                    skippedMessages.append("Skipped blocked custom hotkey '\(item.name)': \(reason)")
                    changes.append(ProfileChange(
                        kind: .skipped,
                        section: "Custom",
                        title: item.name,
                        from: nil,
                        to: format(item.combo, item.isEnabled),
                        details: details,
                        fullDetails: fullDetails,
                        warning: buildWarning(existingCollisionName: nil),
                        hasUUIDCollision: false,
                        risk: risk,
                        disabledByPolicy: false,
                        isMultiLine: isMultiLine,
                        advisoryNote: advisoryNote
                    ))
                    continue
                }

                if let idx = workingHotkeys.firstIndex(where: { $0.id == item.id }) {
                    let existing = workingHotkeys[idx]
                    if existing.name == item.name && existing.action == item.action {
                        if existing == item {
                            changes.append(ProfileChange(
                                kind: .unchanged,
                                section: "Custom",
                                title: item.name,
                                from: format(existing.combo, existing.isEnabled),
                                to: format(item.combo, item.isEnabled),
                                details: details,
                                fullDetails: fullDetails,
                                warning: buildWarning(existingCollisionName: nil),
                                hasUUIDCollision: false,
                                risk: risk,
                                disabledByPolicy: false,
                                isMultiLine: isMultiLine,
                                advisoryNote: advisoryNote
                            ))
                        } else if risk.isGuardedByPolicy {
                            switch policy {
                            case .skipGuarded:
                                skippedMessages.append("Skipped guarded custom hotkey '\(item.name)' under Skip Guarded policy.")
                                changes.append(ProfileChange(
                                    kind: .skipped,
                                    section: "Custom",
                                    title: item.name,
                                    from: format(existing.combo, existing.isEnabled),
                                    to: format(item.combo, item.isEnabled),
                                    details: details,
                                    fullDetails: fullDetails,
                                    warning: buildWarning(existingCollisionName: nil),
                                    hasUUIDCollision: false,
                                    risk: risk,
                                    disabledByPolicy: false,
                                    isMultiLine: isMultiLine,
                                    advisoryNote: "Skipped by Script Guard"
                                ))
                            case .disableGuarded:
                                var disabledByPolicy = false
                                if item.isEnabled {
                                    item.isEnabled = false
                                    disabledByPolicy = true
                                }
                                if existing == item {
                                    changes.append(ProfileChange(
                                        kind: .unchanged,
                                        section: "Custom",
                                        title: item.name,
                                        from: format(existing.combo, existing.isEnabled),
                                        to: format(item.combo, item.isEnabled),
                                        details: details,
                                        fullDetails: fullDetails,
                                        warning: buildWarning(existingCollisionName: nil),
                                        hasUUIDCollision: false,
                                        risk: risk,
                                        disabledByPolicy: false,
                                        isMultiLine: isMultiLine,
                                        advisoryNote: "Kept disabled by Script Guard"
                                    ))
                                } else {
                                    workingHotkeys[idx] = item
                                    didChangeCustom = true
                                    appliedCount += 1
                                    if disabledByPolicy && !disabledByGuardIDs.contains(item.id) {
                                        disabledByGuardIDs.append(item.id)
                                    }
                                    changes.append(ProfileChange(
                                        kind: .change,
                                        section: "Custom",
                                        title: item.name,
                                        from: format(existing.combo, existing.isEnabled),
                                        to: format(item.combo, item.isEnabled),
                                        details: details,
                                        fullDetails: fullDetails,
                                        warning: buildWarning(existingCollisionName: nil),
                                        hasUUIDCollision: false,
                                        risk: risk,
                                        disabledByPolicy: disabledByPolicy,
                                        isMultiLine: isMultiLine,
                                        advisoryNote: advisoryNote
                                    ))
                                }
                            case .allowGuarded:
                                workingHotkeys[idx] = item
                                didChangeCustom = true
                                appliedCount += 1
                                changes.append(ProfileChange(
                                    kind: .change,
                                    section: "Custom",
                                    title: item.name,
                                    from: format(existing.combo, existing.isEnabled),
                                    to: format(item.combo, item.isEnabled),
                                    details: details,
                                    fullDetails: fullDetails,
                                    warning: buildWarning(existingCollisionName: nil),
                                    hasUUIDCollision: false,
                                    risk: risk,
                                    disabledByPolicy: false,
                                    isMultiLine: isMultiLine,
                                    advisoryNote: advisoryNote
                                ))
                            }
                        } else {
                            workingHotkeys[idx] = item
                            didChangeCustom = true
                            appliedCount += 1
                            changes.append(ProfileChange(
                                kind: .change,
                                section: "Custom",
                                title: item.name,
                                from: format(existing.combo, existing.isEnabled),
                                to: format(item.combo, item.isEnabled),
                                details: details,
                                fullDetails: fullDetails,
                                warning: buildWarning(existingCollisionName: nil),
                                hasUUIDCollision: false,
                                risk: risk,
                                disabledByPolicy: false,
                                isMultiLine: isMultiLine,
                                advisoryNote: advisoryNote
                            ))
                        }
                        continue
                    }
                }

                // UUID collision (existing found with different name or action) or brand new UUID
                let collisionExisting = workingHotkeys.first { $0.id == item.id }
                if policy == .skipGuarded && risk.isGuardedByPolicy {
                    skippedMessages.append("Skipped guarded custom hotkey '\(item.name)' under Skip Guarded policy.")
                    changes.append(ProfileChange(
                        kind: .skipped,
                        section: "Custom",
                        title: item.name,
                        from: nil,
                        to: format(item.combo, item.isEnabled),
                        details: details,
                        fullDetails: fullDetails,
                        warning: buildWarning(existingCollisionName: nil),
                        hasUUIDCollision: false,
                        risk: risk,
                        disabledByPolicy: false,
                        isMultiLine: isMultiLine,
                        advisoryNote: "Skipped by Script Guard"
                    ))
                    continue
                }

                let isCollision = collisionExisting != nil
                if isCollision {
                    var newID = UUID()
                    while usedIDs.contains(newID) { newID = UUID() }
                    item.id = newID
                }
                usedIDs.insert(item.id)

                var disabledByPolicy = false
                if policy == .disableGuarded && risk.isGuardedByPolicy && item.isEnabled {
                    item.isEnabled = false
                    disabledByPolicy = true
                    if !disabledByGuardIDs.contains(item.id) {
                        disabledByGuardIDs.append(item.id)
                    }
                }

                workingHotkeys.append(item)
                didChangeCustom = true
                appliedCount += 1

                changes.append(ProfileChange(
                    kind: .add,
                    section: "Custom",
                    title: item.name,
                    from: nil,
                    to: format(item.combo, item.isEnabled),
                    details: details,
                    fullDetails: fullDetails,
                    warning: buildWarning(existingCollisionName: collisionExisting?.name),
                    hasUUIDCollision: isCollision,
                    risk: risk,
                    disabledByPolicy: disabledByPolicy,
                    isMultiLine: isMultiLine,
                    advisoryNote: advisoryNote
                ))
            }

            if didChangeCustom {
                nextCustomHotkeys = workingHotkeys
            }
        }

        let plan = ImportPlan(
            systemUpdates: systemUpdates,
            appMenuDomains: appMenuDomains,
            validAppMenuDomains: validDomains,
            nextCustomHotkeys: nextCustomHotkeys,
            disabledByGuardIDs: disabledByGuardIDs,
            skippedMessages: skippedMessages,
            appliedCount: appliedCount
        )
        return Resolution(changes: changes, plan: plan)
    }
}
