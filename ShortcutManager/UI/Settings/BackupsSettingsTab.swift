import AppKit
import SwiftUI

struct BackupKindBadge: View {
    let kind: BackupKind

    private var tint: Color {
        switch kind {
        case .baseline: .accentColor
        case .manual: .indigo
        case .automatic: .secondary
        }
    }

    var body: some View {
        Text(kind.label)
            .font(.caption2.weight(.medium))
            .foregroundStyle(kind == .automatic ? .secondary : tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(kind == .automatic ? 0.12 : 0.14), in: Capsule())
            .fixedSize()
    }
}

struct BackupsSettingsTab: View {
    @Environment(ShortcutStore.self) private var store
    @Binding var presentedError: PresentableError?

    private enum BackupSheet: Identifiable, Hashable {
        case inspect(Backup)
        case diff(baselineID: String, target: BackupDiffEndpoint)

        var id: String {
            switch self {
            case .inspect(let backup): "inspect.\(backup.id)"
            case .diff(let baselineID, let target): "diff.\(baselineID).\(target.id)"
            }
        }
    }

    @State private var confirmRestoreBackup: Backup?
    @State private var confirmDeleteBackup: Backup?
    @State private var confirmDeleteCorrupted: CorruptedBackup?
    @State private var presentedSheet: BackupSheet?
    @State private var pendingSheetAfterDismiss: BackupSheet?
    @State private var pendingRestoreAfterDismiss: Backup?
    @State private var isRestoring = false
    @State private var isCreatingSnapshot = false
    @State private var isDeleting = false

    private var isBusy: Bool {
        isRestoring || isCreatingSnapshot || isDeleting || store.isBackupOperationInProgress
    }

    private var snapshotCountSummary: String {
        let validText = store.backups.count == 1 ? "1 snapshot" : "\(store.backups.count) snapshots"
        guard !store.corruptedBackups.isEmpty else { return validText }
        let damagedText = store.corruptedBackups.count == 1 ? "1 damaged" : "\(store.corruptedBackups.count) damaged"
        return "\(validText), \(damagedText)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Automatic & Manual Snapshots")
                    .font(.headline)
                Spacer()
                Button("Reveal in Finder") {
                    do {
                        try store.backupManager.ensureDirectory()
                        if !NSWorkspace.shared.open(store.backupManager.directory) {
                            presentedError = PresentableError(
                                title: "Backups Folder",
                                message: "Couldn't open \(store.backupManager.directory.path) in Finder."
                            )
                        }
                    } catch {
                        presentedError = PresentableError(error, title: "Backups Folder")
                    }
                }
                .fixedSize()

                Button(isCreatingSnapshot ? "Creating Snapshot…" : "Create Snapshot Now") {
                    guard !isBusy else { return }
                    isCreatingSnapshot = true
                    Task {
                        defer { isCreatingSnapshot = false }
                        do {
                            try await store.createBackup(reason: BackupManager.manualBackupReason)
                        } catch {
                            presentedError = PresentableError(error, title: "Backup Failed")
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .fixedSize()
                .disabled(isBusy)
            }

            if store.backups.isEmpty && store.corruptedBackups.isEmpty {
                ContentUnavailableView(
                    "No Backups Yet",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Shortcut Manager creates an automatic snapshot before making its first change to system settings.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if !store.backups.isEmpty {
                        if store.corruptedBackups.isEmpty {
                            validBackupRows
                        } else {
                            Section("Snapshots") {
                                validBackupRows
                            }
                        }
                    }

                    if !store.corruptedBackups.isEmpty {
                        Section("Damaged Snapshots") {
                            ForEach(store.corruptedBackups) { corrupted in
                                corruptedBackupRow(corrupted)
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Button("Compare Snapshots…") {
                        guard let first = store.backups.first else { return }
                        openDiff(from: first, to: .currentLive)
                    }
                    .fixedSize()
                    .disabled(isBusy || store.backups.isEmpty)

                    Button("Refresh") {
                        store.refreshBackups()
                    }
                    .fixedSize()
                    .disabled(isBusy)

                    if store.isBackupOperationInProgress || isBusy {
                        ProgressView()
                            .controlSize(.small)
                    }

                    Spacer()

                    Text(snapshotCountSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text("Keeps your original baseline, all manual snapshots, and the 20 most recent automatic safety snapshots.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .onAppear {
            store.refreshBackups()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.refreshBackups()
        }
        .sheet(item: $presentedSheet, onDismiss: {
            if let pending = pendingSheetAfterDismiss {
                pendingSheetAfterDismiss = nil
                presentedSheet = pending
            }
            if let pendingRestore = pendingRestoreAfterDismiss {
                pendingRestoreAfterDismiss = nil
                confirmRestoreBackup = pendingRestore
            }
        }) { sheet in
            switch sheet {
            case .inspect(let backup):
                BackupInspectorSheet(
                    backup: backup,
                    onCompare: { targetBackup in
                        pendingSheetAfterDismiss = .diff(baselineID: targetBackup.id, target: .currentLive)
                    },
                    onRestore: { targetBackup in
                        pendingRestoreAfterDismiss = targetBackup
                    }
                )
                .environment(store)
            case .diff(let baselineID, let target):
                BackupDiffSheet(initialBaselineID: baselineID, initialTarget: target)
                    .environment(store)
            }
        }
        .destructiveConfirmation(
            "Restore Snapshot?",
            item: $confirmRestoreBackup,
            confirmTitle: "Restore Settings",
            message: { backup in
                Self.restoreConfirmationMessage(for: backup)
            },
            onConfirm: { backup in
                guard !isBusy else { return }
                isRestoring = true
                Task {
                    defer { isRestoring = false }
                    do {
                        try await store.restore(backup)
                    } catch {
                        presentedError = PresentableError(error, title: "Restore Failed")
                    }
                }
            }
        )
        .background {
            Color.clear
                .frame(width: 0, height: 0)
                .destructiveConfirmation(
                    item: $confirmDeleteBackup,
                    title: { backup in
                        Self.deleteConfirmationCopy(for: backup, validBackupCount: store.backups.count).title
                    },
                    confirmTitle: { backup in
                        Self.deleteConfirmationCopy(for: backup, validBackupCount: store.backups.count).confirmTitle
                    },
                    message: { backup in
                        Self.deleteConfirmationCopy(for: backup, validBackupCount: store.backups.count).message
                    },
                    onConfirm: { backup in
                        guard !isBusy else { return }
                        isDeleting = true
                        Task {
                            defer { isDeleting = false }
                            do {
                                try await store.deleteBackup(backup)
                            } catch {
                                presentedError = PresentableError(error, title: "Delete Failed")
                            }
                        }
                    }
                )
            Color.clear
                .frame(width: 0, height: 0)
                .destructiveConfirmation(
                    "Delete Damaged Snapshot?",
                    item: $confirmDeleteCorrupted,
                    confirmTitle: "Delete",
                    message: { entry in
                        Self.deleteCorruptedConfirmationCopy(for: entry).message
                    },
                    onConfirm: { entry in
                        guard !isBusy else { return }
                        isDeleting = true
                        Task {
                            defer { isDeleting = false }
                            do {
                                try await store.deleteCorruptedBackup(entry)
                            } catch {
                                presentedError = PresentableError(error, title: "Delete Failed")
                            }
                        }
                    }
                )
        }
    }

    // MARK: Rows

    @ViewBuilder
    private var validBackupRows: some View {
        ForEach(store.backups) { backup in
            validBackupRow(backup)
        }
    }

    private func validBackupRow(_ backup: Backup) -> some View {
        let title = backup.reason.isEmpty ? backup.id : backup.reason
        let timestamp = backup.createdAt.formatted(date: .abbreviated, time: .standard)

        return HStack(spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title)
                            .fontWeight(.medium)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        BackupKindBadge(kind: backup.kind)
                    }
                    Text(timestamp)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                guard !isBusy else { return }
                openInspector(for: backup)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(title), \(backup.kind.label), \(timestamp)")

            Button("Restore…") {
                confirmRestoreBackup = backup
            }
            .fixedSize()
            .disabled(isBusy)
            .accessibilityLabel("Restore \(title) from \(timestamp)")

            Button("Inspect…") {
                openInspector(for: backup)
            }
            .fixedSize()
            .disabled(isBusy)
            .accessibilityLabel("Inspect \(title) from \(timestamp)")

            Menu {
                backupComparisonMenuItems(for: backup)
                Divider()
                Button("Delete Snapshot…", role: .destructive) {
                    confirmDeleteBackup = backup
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(isBusy)
            .accessibilityLabel("More actions for \(title)")
            .help("More actions")
        }
        .contextMenu {
            Button("Inspect…") {
                guard !isBusy else { return }
                openInspector(for: backup)
            }
            Button("Restore…") {
                guard !isBusy else { return }
                confirmRestoreBackup = backup
            }
            Divider()
            backupComparisonMenuItems(for: backup)
            Divider()
            Button("Delete Snapshot…", role: .destructive) {
                guard !isBusy else { return }
                confirmDeleteBackup = backup
            }
        }
    }

    @ViewBuilder
    private func backupComparisonMenuItems(for backup: Backup) -> some View {
        Button("Compare with Current Settings…") {
            openDiff(from: backup, to: .currentLive)
        }
        Button("Compare with Snapshot…") {
            openDiff(from: backup, to: defaultComparisonTarget(for: backup))
        }
        .disabled(store.backups.count < 2)
    }

    private func corruptedBackupRow(_ corrupted: CorruptedBackup) -> some View {
        let timestamp = corrupted.modifiedAt?.formatted(date: .abbreviated, time: .standard) ?? "Unknown modification date"
        return HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(corrupted.id)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("Unreadable snapshot • \(timestamp)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Damaged snapshot \(corrupted.id), \(timestamp)")
            Spacer(minLength: 8)
            Button("Delete…", role: .destructive) {
                confirmDeleteCorrupted = corrupted
            }
            .fixedSize()
            .disabled(isBusy)
            .accessibilityLabel("Delete damaged snapshot \(corrupted.id)")
        }
    }

    // MARK: Actions & Copy

    private func openInspector(for backup: Backup) {
        presentedSheet = .inspect(backup)
    }

    private func openDiff(from baseline: Backup, to target: BackupDiffEndpoint) {
        presentedSheet = .diff(baselineID: baseline.id, target: target)
    }

    private func defaultComparisonTarget(for backup: Backup) -> BackupDiffEndpoint {
        if let other = store.backups.first(where: { $0.id != backup.id }) {
            return .backup(id: other.id)
        }
        return .currentLive
    }

    static func restoreConfirmationMessage(for backup: Backup) -> String {
        let timestamp = backup.createdAt.formatted(date: .abbreviated, time: .standard)
        return "This will restore system shortcuts, app menu shortcuts, and custom global hotkeys to the snapshot from \(timestamp). A safety snapshot of your current settings will be saved first."
    }

    static func deleteConfirmationCopy(
        for backup: Backup,
        validBackupCount: Int
    ) -> (title: String, confirmTitle: String, message: String) {
        let label = backup.reason.isEmpty ? backup.id : backup.reason
        let timestamp = backup.createdAt.formatted(date: .abbreviated, time: .standard)
        let isBaseline = backup.kind == .baseline
        let isLast = validBackupCount <= 1

        switch (isLast, isBaseline) {
        case (true, true):
            return (
                title: "Delete Last Remaining Snapshot?",
                confirmTitle: "Delete Snapshot",
                message: "You are about to delete \"\(label)\" from \(timestamp). No valid backup snapshots will remain, and deleting your original baseline permanently removes the ability to revert to settings captured before Shortcut Manager's first change. This cannot be undone."
            )
        case (true, false):
            return (
                title: "Delete Last Remaining Snapshot?",
                confirmTitle: "Delete Snapshot",
                message: "You are about to delete \"\(label)\" from \(timestamp). No valid backup snapshots will remain after deleting this snapshot. This cannot be undone."
            )
        case (false, true):
            return (
                title: "Delete Original Baseline Snapshot?",
                confirmTitle: "Delete Baseline",
                message: "You are about to delete \"\(label)\" from \(timestamp). Deleting your original baseline snapshot permanently removes the ability to revert to settings captured before Shortcut Manager's first change. This cannot be undone."
            )
        case (false, false):
            return (
                title: "Delete Snapshot?",
                confirmTitle: "Delete Snapshot",
                message: "Delete \"\(label)\" from \(timestamp)? This cannot be undone."
            )
        }
    }

    static func deleteCorruptedConfirmationCopy(for entry: CorruptedBackup) -> (title: String, confirmTitle: String, message: String) {
        (
            title: "Delete Damaged Snapshot?",
            confirmTitle: "Delete",
            message: "Delete damaged snapshot folder \"\(entry.id)\"? This removes the unreadable files from disk and cannot be undone."
        )
    }
}

#if DEBUG
#Preview("Backups Settings") {
    BackupsSettingsTab(presentedError: .constant(nil))
        .environment(PreviewFixtures.makeStore())
        .frame(width: 660, height: 480)
}
#endif
