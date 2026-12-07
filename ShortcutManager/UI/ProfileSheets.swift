import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Import / export profile sheets, shared by the main window and the Settings window.
enum ProfileSheet: Identifiable, Hashable {
    case importProfile(URL)
    case exportProfile

    var id: String {
        switch self {
        case .importProfile(let url): "import.\(url.path)"
        case .exportProfile: "export"
        }
    }
}

/// Resolves a `ProfileSheet` to its sheet view.
struct ProfileSheetContent: View {
    @Environment(ShortcutStore.self) private var store
    let sheet: ProfileSheet

    var body: some View {
        switch sheet {
        case .exportProfile:
            ExportProfileSheet()
                .environment(store)
        case .importProfile(let url):
            ImportProfileSheet(fileURL: url)
                .environment(store)
        }
    }
}

extension View {
    /// Presents the import / export profile sheet for a non-nil `item`.
    func profileSheet(item: Binding<ProfileSheet?>) -> some View {
        sheet(item: item) { sheet in
            ProfileSheetContent(sheet: sheet)
        }
    }
}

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
            ui.presentedSheet = .profile(.importProfile(url))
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
        .resizableSheet(.exportProfile)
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
    @State private var scriptPolicy: ScriptImportPolicy = .default
    @State private var selectedChangeID: ProfileChange.ID?
    @State private var isInspectorExpanded = false

    private var hasBlockedItems: Bool {
        changes.contains(where: \.isBlocked)
    }

    private var hasExecutableScripts: Bool {
        changes.contains { $0.risk == .executable }
    }

    private var hasLocalFiles: Bool {
        changes.contains { $0.risk == .localFile }
    }

    private var hasMultiLineScripts: Bool {
        changes.contains(where: \.isMultiLine)
    }

    private var hasCollisions: Bool {
        changes.contains(where: \.hasUUIDCollision)
    }

    private var hasSkippedItems: Bool {
        changes.contains { $0.kind == .skipped }
    }

    private var hasOtherSkippedItems: Bool {
        changes.contains { change in
            guard change.kind == .skipped, !change.isBlocked else { return false }
            if scriptPolicy == .skipGuarded, change.risk?.isGuardedByPolicy == true {
                return false
            }
            return true
        }
    }

    private var hasEnabledGuardedActions: Bool {
        changes.contains { change in
            guard change.risk?.isGuardedByPolicy == true else { return false }
            if change.disabledByPolicy { return true }
            switch change.kind {
            case .add, .change, .skipped:
                return !change.to.hasSuffix(" (off)")
            case .unchanged:
                return false
            }
        }
    }

    static func hasApplicableChanges(in changes: [ProfileChange]) -> Bool {
        changes.contains { $0.kind == .add || $0.kind == .change }
    }

    private var hasApplicableChanges: Bool {
        Self.hasApplicableChanges(in: changes)
    }

    private var showWarningsBanner: Bool {
        hasBlockedItems
            || hasExecutableScripts
            || hasLocalFiles
            || hasMultiLineScripts
            || hasCollisions
            || hasSkippedItems
    }

    private static func isInspectable(_ change: ProfileChange) -> Bool {
        change.fullDetails != nil || change.warning != nil || change.advisoryNote != nil
    }

    private static func isFlagged(_ change: ProfileChange) -> Bool {
        if let risk = change.risk, risk != .safe { return true }
        return change.hasUUIDCollision || change.isMultiLine || change.warning != nil || change.advisoryNote != nil
    }

    private static func riskSort(_ lhs: ProfileChange, _ rhs: ProfileChange) -> Bool {
        let lPriority = lhs.risk?.sortPriority ?? 4
        let rPriority = rhs.risk?.sortPriority ?? 4
        if lPriority != rPriority { return lPriority < rPriority }
        if lhs.hasUUIDCollision != rhs.hasUUIDCollision { return lhs.hasUUIDCollision }
        if lhs.isMultiLine != rhs.isMultiLine { return lhs.isMultiLine }
        let lFlag = lhs.warning != nil || lhs.advisoryNote != nil
        let rFlag = rhs.warning != nil || rhs.advisoryNote != nil
        if lFlag != rFlag { return lFlag }
        return false
    }

    private var inspectorState: (items: [ProfileChange], contextHeader: String) {
        if let selectedChangeID,
           let selected = changes.first(where: { $0.id == selectedChangeID }),
           Self.isInspectable(selected) {
            return ([selected], "Selected: \(selected.section) — \(selected.title)")
        }
        let allInspectable = changes.filter(Self.isInspectable)
        let flagged = allInspectable.filter(Self.isFlagged).sorted(by: Self.riskSort)
        if !flagged.isEmpty {
            return (flagged, "Flagged Actions (\(flagged.count)) — Select any row above to inspect")
        }
        let sortedAll = allInspectable.sorted(by: Self.riskSort)
        return (sortedAll, "Actions (\(sortedAll.count)) — Select any row above to inspect")
    }

    private var primaryActionTitle: String? {
        guard profile != nil, !changes.isEmpty else { return nil }
        if isApplying { return "Applying…" }
        if scriptPolicy == .allowGuarded && hasEnabledGuardedActions {
            return "Import & Enable Scripts"
        }
        return "Apply Import"
    }

    var body: some View {
        let inspector = inspectorState
        VStack(alignment: .leading, spacing: 10) {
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
                        hasBlockedItems: hasBlockedItems,
                        hasExecutableScripts: hasExecutableScripts,
                        hasLocalFiles: hasLocalFiles,
                        hasMultiLineScripts: hasMultiLineScripts,
                        hasCollisions: hasCollisions,
                        hasOtherSkippedItems: hasOtherSkippedItems,
                        hasEnabledGuardedActions: hasEnabledGuardedActions,
                        isInspectorExpanded: isInspectorExpanded,
                        scriptPolicy: $scriptPolicy
                    )
                }

                Text("A safety backup will be created automatically before applying these changes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ImportChangesTable(changes: changes, selectedChangeID: $selectedChangeID)

                if !inspector.items.isEmpty {
                    ImportActionInspector(
                        inspectableChanges: inspector.items,
                        contextHeader: inspector.contextHeader,
                        isExpanded: $isInspectorExpanded
                    )
                }
            }

            if let applyError {
                StatusBanner(severity: .error, message: applyError, tintText: true)
            }

            SheetFooterButtons(
                primaryTitle: primaryActionTitle,
                isPrimaryDisabled: !hasApplicableChanges,
                isBusy: isApplying,
                onCancel: { dismiss() },
                onPrimary: applyImport
            )
        }
        .padding(16)
        .resizableSheet(.importProfile)
        .interactiveDismissDisabled(isApplying)
        .task(id: fileURL) {
            await loadProfile()
        }
        .onChange(of: scriptPolicy) { _, newPolicy in
            guard let profile else { return }
            changes = store.previewImport(profile, policy: newPolicy)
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
            let preview = store.previewImport(decoded, policy: scriptPolicy)
            changes = preview
            isInspectorExpanded = preview.contains(where: Self.isFlagged)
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
                try await store.applyImport(profile, policy: scriptPolicy, sourceName: fileURL.lastPathComponent)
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
