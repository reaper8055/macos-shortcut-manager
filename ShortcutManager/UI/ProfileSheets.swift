import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum ProfileFilePanels {
    static func chooseProfileURL() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = "Select a Shortcut Manager profile (.json) to preview and import."
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func importProfile(ui: UIState) {
        if let url = chooseProfileURL() {
            ui.presentedSheet = .importProfile(url)
        }
    }
}

struct ExportProfileSheet: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var includeSystem = true
    @State private var includeAppMenus = true
    @State private var includeCustom = true
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Export Shortcut Profile")
                    .font(.title3.bold())

                Text("Choose which sections to include in the exported JSON file:")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)

            Divider()

            Form {
                Section {
                    Toggle("Customized System Shortcuts (\(store.systemEntries.filter(\.isCustomized).count))", isOn: $includeSystem)
                    Toggle("App Menu Shortcuts (\(store.appMenuEntries.count))", isOn: $includeAppMenus)
                    Toggle("Custom Global Hotkeys (\(store.customHotkeys.count))", isOn: $includeCustom)
                }
            }
            .formStyle(.grouped)

            if let errorMessage {
                StatusBanner(severity: .error, message: errorMessage, tintText: true)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            }

            Divider()

            SheetFooterButtons(
                primaryTitle: "Export…",
                isPrimaryDisabled: !includeSystem && !includeAppMenus && !includeCustom,
                onCancel: { dismiss() },
                onPrimary: exportFile
            )
            .padding(20)
        }
        .frame(width: 440)
    }

    private func exportFile() {
        let profile = store.makeProfile(
            includeSystem: includeSystem,
            includeAppMenus: includeAppMenus,
            includeCustom: includeCustom
        )
        do {
            let data = try ProfileCodec.encode(profile)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "shortcuts-profile.json"
            if panel.runModal() == .OK, let url = panel.url {
                try data.write(to: url, options: .atomic)
                dismiss()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct ImportProfileSheet: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let fileURL: URL

    @State private var profile: ShortcutProfile?
    @State private var changes: [ProfileChange] = []
    @State private var loadError: String?
    @State private var applyError: String?
    @State private var isApplying = false
    @State private var disableExecutableScripts = true
    @State private var selectedChangeID: ProfileChange.ID?
    @State private var isInspectorExpanded = false

    private var hasMultiLineScripts: Bool {
        profile?.containsMultiLineScripts == true
    }

    private var hasNonWebURLs: Bool {
        profile?.containsNonWebURLs == true
    }

    private var hasCollisions: Bool {
        changes.contains(where: \.hasUUIDCollision)
    }

    private var hasSkippedItems: Bool {
        changes.contains { $0.kind == .skipped }
    }

    static func hasApplicableChanges(in changes: [ProfileChange]) -> Bool {
        changes.contains { $0.kind == .add || $0.kind == .change }
    }

    private var hasApplicableChanges: Bool {
        Self.hasApplicableChanges(in: changes)
    }

    private var showWarningsBanner: Bool {
        profile?.containsExecutableScripts == true || hasMultiLineScripts || hasCollisions || hasSkippedItems
    }

    private var inspectableChanges: [ProfileChange] {
        if let selectedChangeID,
           let selected = changes.first(where: { $0.id == selectedChangeID }),
           (selected.fullDetails != nil || selected.warning != nil) {
            return [selected]
        }
        return changes.filter { $0.fullDetails != nil || $0.warning != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import Profile Preview")
                .font(.title3.bold())

            Text(fileURL.lastPathComponent)
                .font(.caption)
                .foregroundStyle(.secondary)

            if let loadError {
                ContentUnavailableView(
                    "Cannot Import Profile",
                    systemImage: "exclamationmark.triangle",
                    description: Text(loadError)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if profile == nil {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Loading profile…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if changes.isEmpty {
                ContentUnavailableView(
                    "No Shortcuts in Profile",
                    systemImage: "doc",
                    description: Text("This profile does not contain any changes.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if showWarningsBanner {
                    ImportWarningsBanner(
                        containsExecutableScripts: profile?.containsExecutableScripts == true,
                        hasMultiLineScripts: hasMultiLineScripts,
                        hasNonWebURLs: hasNonWebURLs,
                        hasCollisions: hasCollisions,
                        hasSkippedItems: hasSkippedItems,
                        disableExecutableScripts: $disableExecutableScripts
                    )
                }

                Text("A safety backup will be created automatically before applying these changes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ImportChangesTable(changes: changes, selectedChangeID: $selectedChangeID)

                if !inspectableChanges.isEmpty {
                    ImportActionInspector(
                        inspectableChanges: inspectableChanges,
                        isExpanded: $isInspectorExpanded
                    )
                }
            }

            if let applyError {
                StatusBanner(severity: .error, message: applyError, tintText: true)
            }

            SheetFooterButtons(
                primaryTitle: (profile != nil && !changes.isEmpty) ? (isApplying ? "Applying…" : "Apply Import") : nil,
                isPrimaryDisabled: !hasApplicableChanges,
                isBusy: isApplying,
                onCancel: { dismiss() },
                onPrimary: applyImport
            )
        }
        .padding(20)
        .frame(minWidth: 620, idealWidth: 660, minHeight: 440, idealHeight: 480)
        .interactiveDismissDisabled(isApplying)
        .task(id: fileURL) {
            await loadProfile()
        }
    }

    private func loadProfile() async {
        profile = nil
        changes = []
        loadError = nil
        let url = fileURL
        do {
            let decoded = try await Task.detached(priority: .userInitiated) {
                try ProfileCodec.decode(fileURL: url)
            }.value
            guard !Task.isCancelled else { return }
            profile = decoded
            let preview = store.previewImport(decoded)
            changes = preview
            isInspectorExpanded = decoded.containsMultiLineScripts
                || decoded.containsNonWebURLs
                || preview.contains { $0.warning != nil }
        } catch {
            guard !Task.isCancelled else { return }
            loadError = error.localizedDescription
        }
    }

    private func applyImport() {
        guard let profile, hasApplicableChanges, !isApplying else { return }
        applyError = nil
        isApplying = true
        Task {
            do {
                try await store.applyImport(profile, disableExecutableScripts: disableExecutableScripts)
                isApplying = false
                dismiss()
            } catch {
                isApplying = false
                applyError = PresentableError(error).message
            }
        }
    }
}

#if DEBUG
#Preview("Export Profile Sheet") {
    ExportProfileSheet()
        .environment(PreviewFixtures.makeStore())
}

#Preview("Import Profile Sheet") {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("preview-profile.json")
    return ImportProfileSheet(fileURL: url)
        .environment(PreviewFixtures.makeStore())
}
#endif
