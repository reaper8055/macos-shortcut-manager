import Foundation

/// An app menu shortcut decoded from a backup snapshot.
struct AppMenuShortcutSnapshot: Identifiable, Hashable, Sendable {
    let domain: String
    let appName: String
    let rawTitle: String
    let displayTitle: String
    let rawKeyEquivalent: String
    let combo: KeyCombo?

    var id: String { "\(domain)|\(rawTitle)" }

    func shortcutDisplay(layout: KeyboardLayout) -> String {
        combo?.display(layout: layout) ?? rawKeyEquivalent
    }
}

/// App menu shortcuts grouped by preference domain inside a decoded snapshot.
struct AppMenuGroup: Identifiable, Hashable, Sendable {
    let domain: String
    let appName: String
    let items: [AppMenuShortcutSnapshot]

    var id: String { domain }
}

/// Pure, Sendable decoded snapshot used by `BackupInspectorSheet` and `BackupDiffEngine`.
struct DecodedBackupSnapshot: Sendable {
    let systemEntries: [ShortcutEntry]
    let customizedSystemEntries: [ShortcutEntry]
    let appMenuGroups: [AppMenuGroup]
    /// Preserves `nil` ("not captured") vs `[]` ("captured, zero hotkeys").
    let customHotkeys: [CustomHotkey]?

    var customizedSystemCount: Int { customizedSystemEntries.count }
    var appMenuCount: Int { appMenuGroups.reduce(0) { $0 + $1.items.count } }
    var appMenuAppCount: Int { appMenuGroups.count }
    var customHotkeyCount: Int? { customHotkeys?.count }
    var appMenuItems: [AppMenuShortcutSnapshot] { appMenuGroups.flatMap(\.items) }
}

enum BackupDiffChangeKind: String, CaseIterable, Hashable, Sendable {
    case added = "Added"
    case removed = "Removed"
    case changed = "Changed"
}

enum BackupDiffSection: String, CaseIterable, Hashable, Sendable {
    case system = "System"
    case appMenu = "App Menu"
    case custom = "Custom"
}

struct BackupDiffItem: Identifiable, Hashable, Sendable {
    let id: String
    let kind: BackupDiffChangeKind
    let section: BackupDiffSection
    let title: String
    let scopeLabel: String
    let oldShortcut: String?
    let newShortcut: String?
    let oldDetails: String?
    let newDetails: String?
    let summary: String
}

struct BackupDiffReport: Hashable, Sendable {
    let items: [BackupDiffItem]
    let customHotkeysSkippedReason: String?

    var addedCount: Int { items.filter { $0.kind == .added }.count }
    var removedCount: Int { items.filter { $0.kind == .removed }.count }
    var changedCount: Int { items.filter { $0.kind == .changed }.count }
}

/// Decodes backup payloads and computes structured diffs between snapshots or live settings.
enum BackupDiffEngine {
    static func decode(
        payload: BackupPayload,
        layout: KeyboardLayout,
        appName: (String) -> String
    ) -> DecodedBackupSnapshot {
        let systemEntries = SymbolicHotKeysProvider.decodeEntries(from: payload.symbolicHotKeys)
        let customizedSystemEntries = systemEntries.filter(\.isCustomized)

        var groups: [AppMenuGroup] = []
        for (domain, items) in payload.appMenus {
            guard !items.isEmpty else { continue }
            let resolvedAppName = appName(domain)
            let decodedItems = items.map { rawTitle, rawKeyEquivalent in
                AppMenuShortcutSnapshot(
                    domain: domain,
                    appName: resolvedAppName,
                    rawTitle: rawTitle,
                    displayTitle: AppMenuShortcutsProvider.displayTitle(rawTitle),
                    rawKeyEquivalent: rawKeyEquivalent,
                    combo: KeyCombo(userKeyEquivalent: rawKeyEquivalent, layout: layout)
                )
            }
            .sorted {
                let cmp = $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.rawTitle < $1.rawTitle
            }
            groups.append(AppMenuGroup(domain: domain, appName: resolvedAppName, items: decodedItems))
        }
        groups.sort {
            let cmp = $0.appName.localizedCaseInsensitiveCompare($1.appName)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return $0.domain < $1.domain
        }

        let normalizedCustom = payload.customHotkeys?.map(ProfileImportPlanner.normalizedCustomHotkey)

        return DecodedBackupSnapshot(
            systemEntries: systemEntries,
            customizedSystemEntries: customizedSystemEntries,
            appMenuGroups: groups,
            customHotkeys: normalizedCustom
        )
    }

    static func diff(
        from baseline: BackupPayload,
        to target: BackupPayload,
        layout: KeyboardLayout,
        appName: (String) -> String
    ) -> BackupDiffReport {
        let decodedBase = decode(payload: baseline, layout: layout, appName: appName)
        let decodedTarget = decode(payload: target, layout: layout, appName: appName)

        var items: [BackupDiffItem] = []
        items.append(contentsOf: diffSystem(from: decodedBase.systemEntries, to: decodedTarget.systemEntries, layout: layout))
        items.append(contentsOf: diffAppMenus(from: decodedBase.appMenuGroups, to: decodedTarget.appMenuGroups, layout: layout))

        let customHotkeysSkippedReason: String?
        if let baseCustom = decodedBase.customHotkeys, let targetCustom = decodedTarget.customHotkeys {
            customHotkeysSkippedReason = nil
            items.append(contentsOf: diffCustomHotkeys(from: baseCustom, to: targetCustom, layout: layout))
        } else {
            customHotkeysSkippedReason = skippedCustomHotkeysMessage(
                hasBaseline: decodedBase.customHotkeys != nil,
                hasTarget: decodedTarget.customHotkeys != nil
            )
        }

        return BackupDiffReport(
            items: items,
            customHotkeysSkippedReason: customHotkeysSkippedReason
        )
    }

    // MARK: Section Diffs

    private static func formatSystemShortcut(_ entry: ShortcutEntry, layout: KeyboardLayout) -> String {
        let keyDisplay = entry.isReadOnly ? "System-managed" : (entry.combo?.display(layout: layout) ?? "None")
        return entry.isEnabled ? keyDisplay : "\(keyDisplay) (off)"
    }

    private static func diffSystem(
        from baseEntries: [ShortcutEntry],
        to targetEntries: [ShortcutEntry],
        layout: KeyboardLayout
    ) -> [BackupDiffItem] {
        var baseByID: [Int: ShortcutEntry] = [:]
        for entry in baseEntries {
            if case .system(let id) = entry.source { baseByID[id] = entry }
        }
        var targetByID: [Int: ShortcutEntry] = [:]
        for entry in targetEntries {
            if case .system(let id) = entry.source { targetByID[id] = entry }
        }

        let allIDs = Set(baseByID.keys).union(targetByID.keys).sorted()
        var results: [BackupDiffItem] = []

        for id in allIDs {
            let old = baseByID[id]
            let new = targetByID[id]

            switch (old, new) {
            case (nil, let new?):
                let newDisplay = formatSystemShortcut(new, layout: layout)
                results.append(BackupDiffItem(
                    id: "system.\(id)",
                    kind: .added,
                    section: .system,
                    title: new.title,
                    scopeLabel: new.category,
                    oldShortcut: nil,
                    newShortcut: newDisplay,
                    oldDetails: nil,
                    newDetails: new.isCustomized ? "Customized" : "Default",
                    summary: "Added \(newDisplay)"
                ))
            case (let old?, nil):
                let oldDisplay = formatSystemShortcut(old, layout: layout)
                results.append(BackupDiffItem(
                    id: "system.\(id)",
                    kind: .removed,
                    section: .system,
                    title: old.title,
                    scopeLabel: old.category,
                    oldShortcut: oldDisplay,
                    newShortcut: nil,
                    oldDetails: old.isCustomized ? "Customized" : "Default",
                    newDetails: nil,
                    summary: "Removed \(oldDisplay)"
                ))
            case (let old?, let new?):
                guard old.combo != new.combo || old.isEnabled != new.isEnabled || old.isReadOnly != new.isReadOnly else {
                    continue
                }
                let oldDisplay = formatSystemShortcut(old, layout: layout)
                let newDisplay = formatSystemShortcut(new, layout: layout)
                let summary: String
                if old.combo == new.combo && old.isReadOnly == new.isReadOnly {
                    summary = new.isEnabled ? "Enabled" : "Disabled"
                } else {
                    summary = "\(oldDisplay) → \(newDisplay)"
                }
                results.append(BackupDiffItem(
                    id: "system.\(id)",
                    kind: .changed,
                    section: .system,
                    title: new.title,
                    scopeLabel: new.category,
                    oldShortcut: oldDisplay,
                    newShortcut: newDisplay,
                    oldDetails: old.isCustomized ? "Customized" : "Default",
                    newDetails: new.isCustomized ? "Customized" : "Default",
                    summary: summary
                ))
            case (nil, nil):
                break
            }
        }
        return results
    }

    private struct MenuKey: Hashable {
        let domain: String
        let rawTitle: String
    }

    private static func diffAppMenus(
        from baseGroups: [AppMenuGroup],
        to targetGroups: [AppMenuGroup],
        layout: KeyboardLayout
    ) -> [BackupDiffItem] {
        var baseMap: [MenuKey: AppMenuShortcutSnapshot] = [:]
        for group in baseGroups {
            for item in group.items {
                baseMap[MenuKey(domain: item.domain, rawTitle: item.rawTitle)] = item
            }
        }
        var targetMap: [MenuKey: AppMenuShortcutSnapshot] = [:]
        for group in targetGroups {
            for item in group.items {
                targetMap[MenuKey(domain: item.domain, rawTitle: item.rawTitle)] = item
            }
        }

        let allKeys = Set(baseMap.keys).union(targetMap.keys).sorted { lhs, rhs in
            let lItem = targetMap[lhs] ?? baseMap[lhs]!
            let rItem = targetMap[rhs] ?? baseMap[rhs]!
            let appCmp = lItem.appName.localizedCaseInsensitiveCompare(rItem.appName)
            if appCmp != .orderedSame { return appCmp == .orderedAscending }
            if lItem.domain != rItem.domain { return lItem.domain < rItem.domain }
            let titleCmp = lItem.displayTitle.localizedCaseInsensitiveCompare(rItem.displayTitle)
            if titleCmp != .orderedSame { return titleCmp == .orderedAscending }
            return lItem.rawTitle < rItem.rawTitle
        }

        var results: [BackupDiffItem] = []
        for key in allKeys {
            let old = baseMap[key]
            let new = targetMap[key]

            switch (old, new) {
            case (nil, let new?):
                let newDisplay = new.shortcutDisplay(layout: layout)
                results.append(BackupDiffItem(
                    id: "menu.\(new.id)",
                    kind: .added,
                    section: .appMenu,
                    title: new.displayTitle,
                    scopeLabel: new.appName,
                    oldShortcut: nil,
                    newShortcut: newDisplay,
                    oldDetails: nil,
                    newDetails: new.domain,
                    summary: "Added in \(new.appName)"
                ))
            case (let old?, nil):
                let oldDisplay = old.shortcutDisplay(layout: layout)
                results.append(BackupDiffItem(
                    id: "menu.\(old.id)",
                    kind: .removed,
                    section: .appMenu,
                    title: old.displayTitle,
                    scopeLabel: old.appName,
                    oldShortcut: oldDisplay,
                    newShortcut: nil,
                    oldDetails: old.domain,
                    newDetails: nil,
                    summary: "Removed from \(old.appName)"
                ))
            case (let old?, let new?):
                guard old.rawKeyEquivalent != new.rawKeyEquivalent || old.combo != new.combo else {
                    continue
                }
                let oldDisplay = old.shortcutDisplay(layout: layout)
                let newDisplay = new.shortcutDisplay(layout: layout)
                results.append(BackupDiffItem(
                    id: "menu.\(new.id)",
                    kind: .changed,
                    section: .appMenu,
                    title: new.displayTitle,
                    scopeLabel: new.appName,
                    oldShortcut: oldDisplay,
                    newShortcut: newDisplay,
                    oldDetails: old.domain,
                    newDetails: new.domain,
                    summary: "\(oldDisplay) → \(newDisplay)"
                ))
            case (nil, nil):
                break
            }
        }
        return results
    }

    private static func formatCustomShortcut(_ hotkey: CustomHotkey, layout: KeyboardLayout) -> String {
        let comboText = hotkey.combo?.display(layout: layout) ?? "None"
        return hotkey.isEnabled ? comboText : "\(comboText) (off)"
    }

    private static func diffCustomHotkeys(
        from baseHotkeys: [CustomHotkey],
        to targetHotkeys: [CustomHotkey],
        layout: KeyboardLayout
    ) -> [BackupDiffItem] {
        let baseByID = Dictionary(baseHotkeys.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let targetByID = Dictionary(targetHotkeys.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })

        let allIDs = Set(baseByID.keys).union(targetByID.keys).sorted { lhs, rhs in
            let lName = (targetByID[lhs] ?? baseByID[lhs])?.name ?? ""
            let rName = (targetByID[rhs] ?? baseByID[rhs])?.name ?? ""
            let cmp = lName.localizedCaseInsensitiveCompare(rName)
            if cmp != .orderedSame { return cmp == .orderedAscending }
            return lhs.uuidString < rhs.uuidString
        }

        var results: [BackupDiffItem] = []
        for id in allIDs {
            let old = baseByID[id]
            let new = targetByID[id]

            switch (old, new) {
            case (nil, let new?):
                results.append(BackupDiffItem(
                    id: "custom.\(id.uuidString)",
                    kind: .added,
                    section: .custom,
                    title: new.name,
                    scopeLabel: new.action.kind.label,
                    oldShortcut: nil,
                    newShortcut: formatCustomShortcut(new, layout: layout),
                    oldDetails: nil,
                    newDetails: new.action.fullDetails,
                    summary: new.action.summary
                ))
            case (let old?, nil):
                results.append(BackupDiffItem(
                    id: "custom.\(id.uuidString)",
                    kind: .removed,
                    section: .custom,
                    title: old.name,
                    scopeLabel: old.action.kind.label,
                    oldShortcut: formatCustomShortcut(old, layout: layout),
                    newShortcut: nil,
                    oldDetails: old.action.fullDetails,
                    newDetails: nil,
                    summary: old.action.summary
                ))
            case (let old?, let new?):
                guard old != new else { continue }
                var changes: [String] = []
                if old.name != new.name {
                    changes.append("Renamed from \"\(old.name)\"")
                }
                if old.combo != new.combo {
                    let oldCombo = old.combo?.display(layout: layout) ?? "None"
                    let newCombo = new.combo?.display(layout: layout) ?? "None"
                    changes.append("Shortcut \(oldCombo) → \(newCombo)")
                }
                if old.isEnabled != new.isEnabled {
                    changes.append(new.isEnabled ? "Enabled" : "Disabled")
                }
                if old.action != new.action {
                    changes.append("Action updated")
                }
                results.append(BackupDiffItem(
                    id: "custom.\(id.uuidString)",
                    kind: .changed,
                    section: .custom,
                    title: new.name,
                    scopeLabel: new.action.kind.label,
                    oldShortcut: formatCustomShortcut(old, layout: layout),
                    newShortcut: formatCustomShortcut(new, layout: layout),
                    oldDetails: old.action.fullDetails,
                    newDetails: new.action.fullDetails,
                    summary: changes.joined(separator: "; ")
                ))
            case (nil, nil):
                break
            }
        }
        return results
    }

    private static func skippedCustomHotkeysMessage(hasBaseline: Bool, hasTarget: Bool) -> String {
        switch (hasBaseline, hasTarget) {
        case (false, false):
            "Custom global hotkeys were not captured in either endpoint, so custom hotkey differences were skipped."
        case (false, true):
            "Custom global hotkeys were not captured in the baseline snapshot, so custom hotkey differences were skipped."
        case (true, false):
            "Custom global hotkeys were not captured in the target endpoint, so custom hotkey differences were skipped."
        case (true, true):
            ""
        }
    }
}
