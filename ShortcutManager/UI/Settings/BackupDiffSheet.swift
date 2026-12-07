import SwiftUI

enum BackupDiffEndpoint: Hashable, Identifiable, Sendable {
    case backup(id: String)
    case currentLive

    var id: String {
        switch self {
        case .backup(let id): "backup.\(id)"
        case .currentLive: "currentLive"
        }
    }
}

struct BackupDiffSheet: View {
    private struct DiffComputationKey: Equatable {
        let baselineID: String?
        let target: BackupDiffEndpoint
        let backupIDs: [String]
        let storeRevision: Int
    }

    @Environment(ShortcutStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var baselineBackupID: String
    @State private var targetEndpoint: BackupDiffEndpoint
    @State private var activeKinds: Set<BackupDiffChangeKind> = Set(BackupDiffChangeKind.allCases)
    @State private var searchText = ""
    @State private var selectedItemID: BackupDiffItem.ID?
    @State private var isDetailsExpanded = false
    @State private var report: BackupDiffReport?
    @State private var loadError: String?

    init(initialBaselineID: String? = nil, initialTarget: BackupDiffEndpoint = .currentLive) {
        _baselineBackupID = State(initialValue: initialBaselineID ?? "")
        _targetEndpoint = State(initialValue: initialTarget)
    }

    private var effectiveBaselineID: String? {
        if store.backups.contains(where: { $0.id == baselineBackupID }) {
            return baselineBackupID
        }
        return store.backups.first?.id
    }

    private var effectiveTarget: BackupDiffEndpoint {
        if case .backup(let id) = targetEndpoint,
           !store.backups.contains(where: { $0.id == id }) {
            return .currentLive
        }
        return targetEndpoint
    }

    private var isSameEndpoint: Bool {
        guard let baselineID = effectiveBaselineID else { return false }
        if case .backup(let targetID) = effectiveTarget {
            return baselineID == targetID
        }
        return false
    }

    private var canSwap: Bool {
        if case .currentLive = effectiveTarget { return false }
        return store.backups.count >= 2
    }

    private var computationKey: DiffComputationKey {
        DiffComputationKey(
            baselineID: effectiveBaselineID,
            target: effectiveTarget,
            backupIDs: store.backups.map(\.id),
            storeRevision: store.revision
        )
    }

    private var filteredItems: [BackupDiffItem] {
        guard let report else { return [] }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return report.items.filter { item in
            guard activeKinds.contains(item.kind) else { return false }
            guard !query.isEmpty else { return true }
            return item.title.localizedCaseInsensitiveContains(query)
                || item.scopeLabel.localizedCaseInsensitiveContains(query)
                || item.section.rawValue.localizedCaseInsensitiveContains(query)
                || (item.oldShortcut?.localizedCaseInsensitiveContains(query) ?? false)
                || (item.newShortcut?.localizedCaseInsensitiveContains(query) ?? false)
                || item.summary.localizedCaseInsensitiveContains(query)
        }
    }

    private var selectedItem: BackupDiffItem? {
        guard let selectedItemID else { return nil }
        return filteredItems.first { $0.id == selectedItemID }
    }

    private var inspectableItem: BackupDiffItem? {
        if let selected = selectedItem,
           selected.section == .custom,
           (selected.oldDetails != nil || selected.newDetails != nil) {
            return selected
        }
        return filteredItems.first { $0.section == .custom && ($0.oldDetails != nil || $0.newDetails != nil) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Compare Snapshots")
                .font(.title3.bold())

            if effectiveBaselineID == nil {
                ContentUnavailableView(
                    "No Snapshots to Compare",
                    systemImage: "arrow.left.arrow.right",
                    description: Text("Create a snapshot first to compare shortcut changes over time.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                endpointPickerBar

                if let loadError {
                    StatusBanner(severity: .error, message: loadError, tintText: true)
                }

                if let skippedReason = report?.customHotkeysSkippedReason {
                    StatusBanner(severity: .warning, message: skippedReason)
                }

                filterRow

                contentBody

                if inspectableItem != nil {
                    scriptDiffInspector
                }
            }

            footerBar
        }
        .padding(20)
        .resizableSheet(.backupDiff)
        .task(id: computationKey) {
            computeDiff()
        }
        .onChange(of: selectedItemID) { _, _ in
            if let selected = selectedItem,
               selected.section == .custom,
               selected.oldDetails != selected.newDetails,
               (selected.oldDetails?.contains("\n") == true || selected.newDetails?.contains("\n") == true) {
                isDetailsExpanded = true
            }
        }
    }

    // MARK: Subviews

    private var endpointPickerBar: some View {
        let fromBinding = Binding<String>(
            get: { effectiveBaselineID ?? "" },
            set: { baselineBackupID = $0 }
        )
        let toBinding = Binding<BackupDiffEndpoint>(
            get: { effectiveTarget },
            set: { targetEndpoint = $0 }
        )

        return HStack(spacing: 8) {
            Picker("From", selection: fromBinding) {
                ForEach(store.backups) { backup in
                    Text(snapshotLabel(backup)).tag(backup.id)
                }
            }
            .frame(maxWidth: .infinity)

            Button {
                guard case .backup(let targetID) = effectiveTarget,
                      let currentBaseline = effectiveBaselineID else { return }
                baselineBackupID = targetID
                targetEndpoint = .backup(id: currentBaseline)
            } label: {
                Image(systemName: "arrow.left.arrow.right")
            }
            .disabled(!canSwap)
            .help(canSwap ? "Swap From and To snapshots" : "Select snapshots in both pickers to swap")
            .accessibilityLabel("Swap From and To snapshots")

            Picker("To", selection: toBinding) {
                Text("Current Live Settings").tag(BackupDiffEndpoint.currentLive)
                Divider()
                ForEach(store.backups) { backup in
                    Text(snapshotLabel(backup)).tag(BackupDiffEndpoint.backup(id: backup.id))
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var filterRow: some View {
        HStack(spacing: 8) {
            filterPill(kind: .added, count: report?.addedCount ?? 0, color: .green)
            filterPill(kind: .removed, count: report?.removedCount ?? 0, color: .red)
            filterPill(kind: .changed, count: report?.changedCount ?? 0, color: .orange)

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                TextField("Filter changes…", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 160, maxWidth: 230)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear filter")
                }
            }
        }
    }

    private func filterPill(kind: BackupDiffChangeKind, count: Int, color: Color) -> some View {
        let isActive = activeKinds.contains(kind)
        return Button {
            if isActive {
                activeKinds.remove(kind)
            } else {
                activeKinds.insert(kind)
            }
        } label: {
            Text("\(kind.rawValue) (\(count))")
                .font(.caption.weight(.medium))
                .foregroundStyle(isActive ? color : .secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    (isActive ? color.opacity(DesignTokens.Opacity.pillFill) : Color.secondary.opacity(DesignTokens.Opacity.infoTint)),
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .strokeBorder(isActive ? color.opacity(DesignTokens.Opacity.activeBorder) : Color.clear, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    @ViewBuilder
    private var contentBody: some View {
        if isSameEndpoint {
            ContentUnavailableView(
                "Same Snapshot Selected",
                systemImage: "equal.circle",
                description: Text("Choose two different endpoints above to compare their shortcuts.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let report, report.items.isEmpty, loadError == nil {
            ContentUnavailableView(
                "No Shortcut Differences",
                systemImage: "checkmark.circle",
                description: Text("All compared shortcuts match between these two endpoints.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filteredItems.isEmpty, loadError == nil {
            ContentUnavailableView {
                Label("No Matching Changes", systemImage: "magnifyingglass")
            } description: {
                Text("No differences match the selected change filters or search query.")
            } actions: {
                Button("Reset Filters") {
                    activeKinds = Set(BackupDiffChangeKind.allCases)
                    searchText = ""
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Table(filteredItems, selection: $selectedItemID) {
                TableColumn("Change") { item in
                    Text(item.kind.rawValue)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(changeKindColor(item.kind))
                }
                .width(72)

                TableColumn("Section") { item in
                    Text(item.section.rawValue)
                        .foregroundStyle(.secondary)
                }
                .width(76)

                TableColumn("Shortcut") { item in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(item.scopeLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .width(min: 140, ideal: 185)

                TableColumn("Before") { item in
                    Text(item.oldShortcut ?? "—")
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(item.oldShortcut == nil ? .tertiary : .secondary)
                }
                .width(min: 85, ideal: 105)

                TableColumn("After") { item in
                    Text(item.newShortcut ?? "—")
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(item.newShortcut == nil ? .tertiary : .primary)
                }
                .width(min: 85, ideal: 105)

                TableColumn("Details") { item in
                    Text(item.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .width(min: 95, ideal: 140)
            }
            .frame(minHeight: 190)
        }
    }

    @ViewBuilder
    private var scriptDiffInspector: some View {
        if let item = inspectableItem {
            DisclosureGroup("Before / After Action & Script", isExpanded: $isDetailsExpanded) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(item.section.rawValue): \(item.title)")
                        .font(.caption.weight(.semibold))
                    HStack(alignment: .top, spacing: 10) {
                        detailBlock(title: "Before", text: item.oldDetails ?? "Not present")
                        detailBlock(title: "After", text: item.newDetails ?? "Removed")
                    }
                }
                .padding(.top, 4)
            }
            .font(.caption.bold())
        }
    }

    private func detailBlock(title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            ScrollView {
                Text(text)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 88)
            .padding(6)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(token: DesignTokens.Radius.chip))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footerBar: some View {
        HStack {
            if let report {
                let total = report.items.count
                Text(total == 1 ? "1 difference" : "\(total) differences")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Done") {
                dismiss()
            }
            .fixedSize()
            .keyboardShortcut(.cancelAction)
        }
    }

    // MARK: Helpers

    private func snapshotLabel(_ backup: Backup) -> String {
        let title = backup.reason.isEmpty ? backup.id : backup.reason
        let timestamp = backup.createdAt.formatted(date: .abbreviated, time: .standard)
        return "\(title) (\(timestamp))"
    }

    private func changeKindColor(_ kind: BackupDiffChangeKind) -> Color {
        switch kind {
        case .added: .green
        case .removed: .red
        case .changed: .orange
        }
    }

    private func computeDiff() {
        loadError = nil
        guard let baselineID = effectiveBaselineID,
              let baselineBackup = store.backups.first(where: { $0.id == baselineID }) else {
            report = nil
            return
        }

        if case .backup(let targetID) = effectiveTarget, targetID == baselineID {
            report = BackupDiffReport(items: [], customHotkeysSkippedReason: nil)
            return
        }

        do {
            let baselinePayload = try store.loadBackupPayload(baselineBackup)
            let targetPayload: BackupPayload
            switch effectiveTarget {
            case .currentLive:
                targetPayload = store.currentLiveBackupPayload()
            case .backup(let targetID):
                guard let targetBackup = store.backups.first(where: { $0.id == targetID }) else {
                    report = nil
                    return
                }
                targetPayload = try store.loadBackupPayload(targetBackup)
            }

            report = BackupDiffEngine.diff(
                from: baselinePayload,
                to: targetPayload,
                layout: KeyboardLayout.shared,
                appName: InstalledApps.displayName(for:)
            )
        } catch {
            report = nil
            loadError = error.localizedDescription
        }
    }
}

#if DEBUG
#Preview("Backup Diff") {
    let store = PreviewFixtures.makeStore()
    let backup = try? store.backupManager.createSnapshot(reason: "Before edit")
    return BackupDiffSheet(initialBaselineID: backup?.id, initialTarget: .currentLive)
        .environment(store)
}
#endif
