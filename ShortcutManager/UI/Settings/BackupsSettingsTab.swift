import AppKit
import SwiftUI

struct BackupsSettingsTab: View {
    @Environment(ShortcutStore.self) private var store
    @Binding var presentedError: PresentableError?

    @State private var confirmRestoreBackup: Backup?
    @State private var isRestoring = false
    @State private var isCreatingSnapshot = false

    private var isBusy: Bool {
        isRestoring || isCreatingSnapshot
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
                            try await store.createBackup(reason: "Manual snapshot")
                        } catch {
                            presentedError = PresentableError(error, title: "Backup Failed")
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .fixedSize()
                .disabled(isBusy)
            }

            if store.backups.isEmpty {
                ContentUnavailableView(
                    "No Backups Yet",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Shortcut Manager creates an automatic snapshot before making its first change to system settings.")
                )
            } else {
                List(store.backups) { backup in
                    let title = backup.reason.isEmpty ? backup.id : backup.reason
                    let timestamp = backup.createdAt.formatted(date: .abbreviated, time: .standard)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .fontWeight(.medium)
                            Text(timestamp)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(title), \(timestamp)")
                        Spacer()
                        Button("Restore…") {
                            confirmRestoreBackup = backup
                        }
                        .fixedSize()
                        .disabled(isBusy)
                        .accessibilityLabel("Restore \(title) from \(timestamp)")
                    }
                }
            }
        }
        .padding(20)
        .destructiveConfirmation(
            "Restore Backup?",
            item: $confirmRestoreBackup,
            confirmTitle: "Restore Settings",
            message: { backup in
                "This will restore system and app menu shortcuts to the snapshot from \(backup.createdAt.formatted()). A new backup of your current state will be saved first."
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
    }
}

#if DEBUG
#Preview("Backups Settings") {
    BackupsSettingsTab(presentedError: .constant(nil))
        .environment(PreviewFixtures.makeStore())
        .frame(width: 500, height: 360)
        .padding()
}
#endif
