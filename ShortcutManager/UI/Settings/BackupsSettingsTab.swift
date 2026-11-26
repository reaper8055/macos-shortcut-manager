import AppKit
import SwiftUI

struct BackupsSettingsTab: View {
    @Environment(ShortcutStore.self) private var store
    @Binding var presentedError: PresentableError?

    @State private var confirmRestoreBackup: Backup?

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
                Button("Create Snapshot Now") {
                    Task {
                        do {
                            try await store.createBackup(reason: "Manual snapshot")
                        } catch {
                            presentedError = PresentableError(error, title: "Backup Failed")
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .fixedSize()
            }

            if store.backups.isEmpty {
                ContentUnavailableView(
                    "No Backups Yet",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Shortcut Manager creates an automatic snapshot before making its first change to system settings.")
                )
            } else {
                List(store.backups) { backup in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(backup.reason.isEmpty ? backup.id : backup.reason)
                                .fontWeight(.medium)
                            Text(backup.createdAt.formatted(date: .abbreviated, time: .standard))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Restore…") {
                            confirmRestoreBackup = backup
                        }
                        .fixedSize()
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
                Task {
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
