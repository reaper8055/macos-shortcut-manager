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
    @State private var errorMessage: String?
    @State private var disableExecutableScripts = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import Profile Preview")
                .font(.title3.bold())

            Text(fileURL.lastPathComponent)
                .font(.caption)
                .foregroundStyle(.secondary)

            if let errorMessage {
                ContentUnavailableView("Cannot Import Profile",
                                       systemImage: "exclamationmark.triangle",
                                       description: Text(errorMessage))
            } else if changes.isEmpty {
                ContentUnavailableView("No Shortcuts in Profile",
                                       systemImage: "doc",
                                       description: Text("This profile does not contain any changes."))
            } else {
                if profile?.containsExecutableScripts == true {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("This profile contains custom hotkeys that run shell scripts, AppleScripts, or Shortcuts. Review the Details column carefully before importing.",
                              systemImage: "exclamationmark.shield.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Toggle("Import script & Shortcut hotkeys as disabled (recommended)", isOn: $disableExecutableScripts)
                            .font(.caption)
                    }
                    .padding(10)
                    .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }

                Text("A safety backup will be created automatically before applying these changes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Table(changes) {
                    TableColumn("Action") { item in
                        Text(item.kind.rawValue)
                            .foregroundStyle(item.kind == .unchanged ? .secondary : .primary)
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
                        Text(item.details ?? "—")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(minHeight: 260)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                if let profile, !changes.isEmpty {
                    Button("Apply Import") {
                        Task {
                            await store.applyImport(profile, disableExecutableScripts: disableExecutableScripts)
                            dismiss()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(20)
        .frame(width: 760, height: 500)
        .onAppear {
            do {
                let data = try Data(contentsOf: fileURL)
                let decoded = try ProfileCodec.decode(data)
                profile = decoded
                changes = store.previewImport(decoded)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
