import SwiftUI

struct ProfilesSettingsTab: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui: UIState?
    @Binding var presentedSheet: SettingsSheet?

    var body: some View {
        let pendingReviewIDs = store.pendingImportedReviewIDs
        Form {
            Section("Portable JSON Profiles") {
                HStack {
                    Button("Export Profile…") {
                        presentedSheet = .exportProfile
                    }
                    Button("Import Profile…") {
                        if let url = ProfileFilePanels.chooseProfileURL() {
                            presentedSheet = .importProfile(url)
                        }
                    }
                }
                Text("Profiles let you share or version-control your system shortcuts, app menu shortcuts, and custom hotkeys as a single JSON file.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let summary = store.lastImportSummary,
               !pendingReviewIDs.isEmpty,
               let firstID = pendingReviewIDs.first {
                let count = pendingReviewIDs.count
                let appliedWord = summary.appliedCount == 1 ? "shortcut" : "shortcuts"
                let actionWord = count == 1 ? "action" : "actions"
                Section("Last Import") {
                    StatusBanner(
                        severity: .warning,
                        message: "Imported \(summary.appliedCount) \(appliedWord) — \(count) guarded \(actionWord) imported disabled for review.",
                        systemImage: "exclamationmark.shield.fill",
                        actionTitle: "Review Disabled (\(count))"
                    ) {
                        (ui ?? AppDelegate.ui)?.requestNavigate(
                            sidebar: .custom,
                            selecting: ShortcutEntry.id(forCustom: firstID),
                            clearFilters: true
                        )
                        AppDelegate.showMainWindow()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

#if DEBUG
#Preview("Profiles Settings") {
    ProfilesSettingsTab(presentedSheet: .constant(nil))
        .environment(PreviewFixtures.makeStore())
        .environment(UIState())
        .frame(width: 500, height: 360)
}
#endif
