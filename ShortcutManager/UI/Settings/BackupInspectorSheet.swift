import SwiftUI

struct BackupInspectorSheet: View {
    enum InspectorScope: String, CaseIterable, Identifiable {
        case all = "All"
        case system = "System"
        case appMenus = "App Menus"
        case custom = "Custom"

        var id: String { rawValue }
    }

    struct InspectorRow: Identifiable, Hashable {
        let id: String
        let section: InspectorScope
        let sectionLabel: String
        let scopeLabel: String
        let title: String
        let shortcut: String
        let details: String
        let customHotkey: CustomHotkey?
    }

    @Environment(ShortcutStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let backup: Backup
    var onCompare: ((Backup) -> Void)? = nil
    var onRestore: ((Backup) -> Void)? = nil

    @State private var scope: InspectorScope = .all
    @State private var searchText = ""
    @State private var customizedSystemOnly = true
    @State private var snapshot: DecodedBackupSnapshot?
    @State private var loadError: String?
    @State private var selectedRowID: InspectorRow.ID?
    @State private var isActionViewerExpanded = true

    private var titleText: String {
        backup.reason.isEmpty ? backup.id : backup.reason
    }

    private var timestampText: String {
        backup.createdAt.formatted(date: .abbreviated, time: .standard)
    }

    private var filteredRows: [InspectorRow] {
        guard let snapshot else { return [] }
        let layout = KeyboardLayout.shared
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        var rows: [InspectorRow] = []

        if scope == .all || scope == .system {
            let sourceEntries = customizedSystemOnly ? snapshot.customizedSystemEntries : snapshot.systemEntries
            for entry in sourceEntries {
                let status = entry.isCustomized
                    ? (entry.isEnabled ? "Customized" : "Customized (off)")
                    : (entry.isEnabled ? "Default" : "Default (off)")
                let keyDisplay = entry.isReadOnly
                    ? "System-managed"
                    : (entry.combo?.display(layout: layout) ?? "None")
                let shortcutText = entry.isEnabled ? keyDisplay : "\(keyDisplay) (off)"
                if !query.isEmpty {
                    let matches = entry.matches(query: query, layout: layout)
                        || status.localizedCaseInsensitiveContains(query)
                        || "System".localizedCaseInsensitiveContains(query)
                    if !matches { continue }
                }
                rows.append(InspectorRow(
                    id: "sys.\(entry.id)",
                    section: .system,
                    sectionLabel: "System",
                    scopeLabel: entry.category,
                    title: entry.title,
                    shortcut: shortcutText,
                    details: status,
                    customHotkey: nil
                ))
            }
        }

        if scope == .all || scope == .appMenus {
            for item in snapshot.appMenuItems {
                let shortcutText = item.shortcutDisplay(layout: layout)
                if !query.isEmpty {
                    let entryProxy = ShortcutEntry(
                        source: .appMenu(domain: item.domain, menuTitle: item.rawTitle),
                        title: item.displayTitle,
                        category: item.appName,
                        combo: item.combo,
                        isEnabled: true
                    )
                    let matches = entryProxy.matches(query: query, layout: layout)
                        || item.domain.localizedCaseInsensitiveContains(query)
                        || shortcutText.localizedCaseInsensitiveContains(query)
                        || "App Menu".localizedCaseInsensitiveContains(query)
                    if !matches { continue }
                }
                rows.append(InspectorRow(
                    id: "menu.\(item.id)",
                    section: .appMenus,
                    sectionLabel: "App Menu",
                    scopeLabel: item.appName,
                    title: item.displayTitle,
                    shortcut: shortcutText,
                    details: item.domain,
                    customHotkey: nil
                ))
            }
        }

        if scope == .all || scope == .custom, let customHotkeys = snapshot.customHotkeys {
            for hotkey in customHotkeys {
                let comboDisplay = hotkey.combo?.display(layout: layout) ?? "None"
                let shortcutText = hotkey.isEnabled ? comboDisplay : "\(comboDisplay) (off)"
                if !query.isEmpty {
                    let entryProxy = hotkey.makeShortcutEntry()
                    let matches = entryProxy.matches(query: query, layout: layout)
                        || hotkey.action.kind.label.localizedCaseInsensitiveContains(query)
                        || hotkey.action.value.localizedCaseInsensitiveContains(query)
                        || "Custom".localizedCaseInsensitiveContains(query)
                    if !matches { continue }
                }
                rows.append(InspectorRow(
                    id: "custom.\(hotkey.id.uuidString)",
                    section: .custom,
                    sectionLabel: "Custom",
                    scopeLabel: hotkey.action.kind.label,
                    title: hotkey.name,
                    shortcut: shortcutText,
                    details: hotkey.action.summary,
                    customHotkey: hotkey
                ))
            }
        }

        return rows
    }

    private var selectedCustomHotkey: CustomHotkey? {
        guard let selectedRowID,
              let row = filteredRows.first(where: { $0.id == selectedRowID }) else {
            return nil
        }
        return row.customHotkey
    }

    private var visibleCustomHotkeys: [CustomHotkey] {
        filteredRows.compactMap(\.customHotkey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerView

            if let loadError {
                ContentUnavailableView(
                    "Cannot Open Snapshot",
                    systemImage: "exclamationmark.triangle",
                    description: Text(loadError)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let snapshot {
                summaryPillsRow(snapshot)

                if snapshot.customHotkeys == nil {
                    StatusBanner(
                        severity: .warning,
                        message: "Custom hotkeys: not captured in this snapshot.",
                        recovery: "This snapshot contains only system shortcuts and app menu shortcuts."
                    )
                }

                filterBar

                if filteredRows.isEmpty {
                    emptyStateView(snapshot)
                } else {
                    Table(filteredRows, selection: $selectedRowID) {
                        TableColumn("Section", value: \.sectionLabel)
                            .width(74)
                        TableColumn("Scope", value: \.scopeLabel)
                            .width(min: 95, ideal: 130, max: 170)
                        TableColumn("Shortcut", value: \.title)
                            .width(min: 150, ideal: 210)
                        TableColumn("Keys") { row in
                            Text(row.shortcut)
                                .font(.system(.callout, design: .monospaced))
                        }
                        .width(min: 90, ideal: 110, max: 150)
                        TableColumn("Details") { row in
                            Text(row.details)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .width(min: 90, ideal: 120)
                    }
                    .frame(minHeight: 190)
                }

                if selectedCustomHotkey != nil || !visibleCustomHotkeys.isEmpty {
                    actionAndScriptViewer
                }
            } else {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Loading snapshot…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            footerBar
        }
        .padding(20)
        .resizableSheet(.backupInspector)
        .task(id: backup.id) {
            loadSnapshot()
        }
    }

    // MARK: Subviews

    private var headerView: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(titleText)
                    .font(.title3.bold())
                    .lineLimit(1)
                    .truncationMode(.tail)
                BackupKindBadge(kind: backup.kind)
                Spacer()
            }
            HStack(spacing: 6) {
                Text(timestampText)
                Text("•")
                Text(backup.id)
                    .font(.system(.caption, design: .monospaced))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func summaryPillsRow(_ snapshot: DecodedBackupSnapshot) -> some View {
        HStack(spacing: 8) {
            summaryPill("\(snapshot.customizedSystemCount) customized system")
            summaryPill(
                "\(snapshot.appMenuCount) app menu across \(snapshot.appMenuAppCount) \(snapshot.appMenuAppCount == 1 ? "app" : "apps")"
            )
            if let customCount = snapshot.customHotkeyCount {
                summaryPill("\(customCount) custom")
            } else {
                summaryPill("Custom hotkeys: not captured", isWarning: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func summaryPill(_ text: String, isWarning: Bool = false) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(isWarning ? .orange : .secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                (isWarning ? Color.orange : Color.secondary).opacity(DesignTokens.Opacity.bannerTint),
                in: Capsule()
            )
            .fixedSize()
    }

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Picker("Section", selection: $scope) {
                    ForEach(InspectorScope.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()

                HStack(spacing: 4) {
                    TextField("Search shortcuts, apps, or keys…", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
            }

            HStack {
                Toggle("Customized system only", isOn: $customizedSystemOnly)
                    .disabled(scope == .appMenus || scope == .custom)
                    .fixedSize()
                Spacer()
                Text("\(filteredRows.count) \(filteredRows.count == 1 ? "shortcut" : "shortcuts")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func emptyStateView(_ snapshot: DecodedBackupSnapshot) -> some View {
        let hasQuery = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if hasQuery {
            ContentUnavailableView {
                Label("No Matching Shortcuts", systemImage: "magnifyingglass")
            } description: {
                Text("No shortcuts in this snapshot match \"\(searchText)\".")
            } actions: {
                Button("Clear Search") {
                    searchText = ""
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if scope == .custom && snapshot.customHotkeys == nil {
            ContentUnavailableView(
                "Custom Hotkeys Not Captured",
                systemImage: "bolt.slash",
                description: Text("Custom global hotkeys were not recorded when this snapshot was created.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if (scope == .system || scope == .all) && customizedSystemOnly && snapshot.customizedSystemCount == 0 {
            ContentUnavailableView {
                Label("No Customized System Shortcuts", systemImage: "slider.horizontal.3")
            } description: {
                Text("This snapshot uses macOS defaults for all system shortcuts.")
            } actions: {
                Button("Show All System Shortcuts") {
                    customizedSystemOnly = false
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView(
                "No Shortcuts",
                systemImage: "keyboard",
                description: Text("There are no entries in this section of the snapshot.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var actionAndScriptViewer: some View {
        let hotkey = selectedCustomHotkey ?? visibleCustomHotkeys.first
        return DisclosureGroup("Action & Script", isExpanded: $isActionViewerExpanded) {
            if let hotkey {
                VStack(alignment: .leading, spacing: 4) {
                    Text(selectedCustomHotkey == nil
                         ? "\(hotkey.name) • \(hotkey.action.kind.label) (select a custom hotkey row to switch)"
                         : "\(hotkey.name) • \(hotkey.action.kind.label)")
                        .font(.caption.weight(.semibold))
                    ScrollView {
                        Text(hotkey.action.fullDetails)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 96)
                    .padding(8)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(token: DesignTokens.Radius.chip))
                }
                .padding(.top, 4)
            }
        }
        .font(.caption.bold())
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            if let onCompare {
                Button("Compare…") {
                    onCompare(backup)
                    dismiss()
                }
                .fixedSize()
                .disabled(snapshot == nil)
            }
            if let onRestore {
                Button("Restore…") {
                    onRestore(backup)
                    dismiss()
                }
                .fixedSize()
                .disabled(snapshot == nil)
            }
            Spacer()
            Button("Done") {
                dismiss()
            }
            .fixedSize()
            .keyboardShortcut(.cancelAction)
        }
    }

    private func loadSnapshot() {
        do {
            let payload = try store.loadBackupPayload(backup)
            snapshot = BackupDiffEngine.decode(
                payload: payload,
                layout: KeyboardLayout.shared,
                appName: InstalledApps.displayName(for:)
            )
            loadError = nil
        } catch {
            snapshot = nil
            loadError = error.localizedDescription
        }
    }
}

#if DEBUG
#Preview("Backup Inspector") {
    let store = PreviewFixtures.makeStore()
    let backup = (try? store.backupManager.createSnapshot(reason: "Preview Snapshot"))
        ?? Backup(url: FileManager.default.temporaryDirectory.appendingPathComponent("preview"), createdAt: Date(), reason: "Preview Snapshot")
    return BackupInspectorSheet(backup: backup)
        .environment(store)
}
#endif
