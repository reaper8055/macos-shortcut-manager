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
        VStack(alignment: .leading, spacing: 16) {
            Text("Export Shortcut Profile")
                .font(.title3.bold())

            Text("Choose which sections to include in the exported JSON file:")
                .font(.callout)
                .foregroundStyle(.secondary)

            Form {
                Toggle("Customized System Shortcuts (\(store.systemEntries.filter(\.isCustomized).count))", isOn: $includeSystem)
                Toggle("App Menu Shortcuts (\(store.appMenuEntries.count))", isOn: $includeAppMenus)
                Toggle("Custom Global Hotkeys (\(store.customHotkeys.count))", isOn: $includeCustom)
            }
            .formStyle(.grouped)

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Export…") {
                    exportFile()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!includeSystem && !includeAppMenus && !includeCustom)
            }
        }
        .padding(20)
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
                ContentUnavailableView("Cannot Import Profile",
                                       systemImage: "exclamationmark.triangle",
                                       description: Text(loadError))
            } else if profile == nil {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Loading profile…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if changes.isEmpty {
                ContentUnavailableView("No Shortcuts in Profile",
                                       systemImage: "doc",
                                       description: Text("This profile does not contain any changes."))
            } else {
                if profile?.containsExecutableScripts == true || hasMultiLineScripts || hasCollisions || hasSkippedItems {
                    VStack(alignment: .leading, spacing: 6) {
                        if profile?.containsExecutableScripts == true {
                            Label("This profile contains custom hotkeys that run shell scripts, AppleScripts, Shortcuts, or local/custom URLs. Inspect the full unclipped actions below before importing.",
                                  systemImage: "exclamationmark.shield.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        if hasMultiLineScripts {
                            Label("One or more actions contain multi-line text. Expand the Action & Script Inspector below to read every line.",
                                  systemImage: "text.alignleft")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        if hasNonWebURLs {
                            Label("Includes local file or custom URL scheme actions. Executable targets and non-HTTP(S) schemes will be blocked at runtime.",
                                  systemImage: "link.badge.plus")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        if hasCollisions {
                            Label("One or more custom hotkeys have UUID collisions with existing hotkeys and will be imported as new entries instead of overwriting.",
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        if hasSkippedItems {
                            Label("Some entries are invalid or protected and will be skipped during import.",
                                  systemImage: "info.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if profile?.containsExecutableScripts == true {
                            Toggle("Import script, Shortcut & local URL hotkeys as disabled (recommended)", isOn: $disableExecutableScripts)
                                .font(.caption)
                        }
                    }
                    .padding(10)
                    .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }

                Text("A safety backup will be created automatically before applying these changes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Table(changes, selection: $selectedChangeID) {
                    TableColumn("Action") { item in
                        Text(item.kind.rawValue)
                            .foregroundStyle(item.kind == .skipped ? .orange : (item.kind == .unchanged ? .secondary : .primary))
                    }
                    .width(75)
                    TableColumn("Section", value: \.section)
                        .width(110)
                    TableColumn("Shortcut", value: \.title)
                    TableColumn("Current") { item in
                        Text(item.from ?? "—")
                            .font(.system(.callout, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .width(95)
                    TableColumn("New") { item in
                        Text(item.to)
                            .font(.system(.callout, design: .monospaced))
                    }
                    .width(95)
                    TableColumn("Details") { item in
                        HStack(spacing: 4) {
                            if item.warning != nil {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .font(.caption2)
                                    .help(item.warning ?? "")
                                    .accessibilityLabel(item.warning ?? "Warning")
                            }
                            Text(item.details ?? "—")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(minHeight: 200)

                if !inspectableChanges.isEmpty {
                    DisclosureGroup("Action & Script Inspector (Full Unclipped Text)", isExpanded: $isInspectorExpanded) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(inspectableChanges) { item in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("\(item.section): \(item.title)")
                                            .font(.caption.bold())
                                        if let warning = item.warning {
                                            Text(warning)
                                                .font(.caption)
                                                .foregroundStyle(.orange)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        if let fullDetails = item.fullDetails {
                                            Text(fullDetails)
                                                .font(.system(.caption, design: .monospaced))
                                                .textSelection(.enabled)
                                                .fixedSize(horizontal: false, vertical: true)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(8)
                                                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                                        }
                                    }
                                }
                            }
                            .padding(.top, 6)
                        }
                        .frame(maxHeight: 160)
                    }
                    .font(.caption.bold())
                }
            }

            if let applyError {
                HStack(spacing: 8) {
                    Label(applyError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                    Spacer()
                }
                .padding(8)
                .background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
            }

            HStack {
                if isApplying {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .disabled(isApplying)
                if let profile, !changes.isEmpty {
                    Button(isApplying ? "Applying…" : "Apply Import") {
                        guard !isApplying else { return }
                        applyError = nil
                        isApplying = true
                        Task {
                            let ok = await store.applyImport(profile, disableExecutableScripts: disableExecutableScripts)
                            isApplying = false
                            if ok {
                                dismiss()
                            } else {
                                applyError = store.lastError ?? "Import failed."
                                store.lastError = nil
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isApplying)
                }
            }
        }
        .padding(20)
        .frame(width: 780, height: 560)
        .interactiveDismissDisabled(isApplying)
        .task(id: fileURL) {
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
    }
}
