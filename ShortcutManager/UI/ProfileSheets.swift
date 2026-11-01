import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum ProfileFilePanels {
    static func importProfile(ui: UIState) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = "Select a Shortcut Manager profile (.json) to preview and import."
        if panel.runModal() == .OK, let url = panel.url {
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
                Text("A safety backup will be created automatically before applying these changes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Table(changes) {
                    TableColumn("Action") { item in
                        Text(item.kind.rawValue)
                            .foregroundStyle(item.kind == .unchanged ? .secondary : .primary)
                    }
                    .width(80)
                    TableColumn("Section", value: \.section)
                        .width(120)
                    TableColumn("Shortcut", value: \.title)
                    TableColumn("Current") { item in
                        Text(item.from ?? "—")
                            .font(.system(.callout, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .width(100)
                    TableColumn("New") { item in
                        Text(item.to)
                            .font(.system(.callout, design: .monospaced))
                    }
                    .width(100)
                }
                .frame(minHeight: 260)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                if let profile, !changes.isEmpty {
                    Button("Apply Import") {
                        Task {
                            await store.applyImport(profile)
                            dismiss()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(20)
        .frame(width: 680, height: 460)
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
