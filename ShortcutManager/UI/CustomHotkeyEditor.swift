import SwiftUI

struct CustomHotkeyDetailView: View {
    @Environment(ShortcutStore.self) private var store
    let hotkeyID: UUID

    @State private var draft = CustomHotkey(name: "", combo: nil, action: HotkeyAction(kind: .launchApp, value: ""))
    @State private var lastSynced: CustomHotkey?
    @State private var hasExternalUpdate = false
    @State private var shortcutsList: [String] = []
    @State private var isTesting = false
    @State private var testTask: Task<Void, Never>?
    @State private var confirmDelete = false

    private var current: CustomHotkey? { store.customHotkey(id: hotkeyID) }

    var body: some View {
        ScrollView {
            if let current {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Custom Global Hotkey", systemImage: "bolt.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(current.name.isEmpty ? "Untitled Hotkey" : current.name)
                                .font(.title2.bold())
                            Text(current.action.summary)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }

                    if hasExternalUpdate {
                        HStack(spacing: 8) {
                            Label("This hotkey was updated externally. Reload to discard your unsaved edits.",
                                  systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption)
                                .foregroundStyle(.orange)
                            Spacer()
                            Button("Reload") { sync() }
                                .font(.caption)
                        }
                        .padding(8)
                        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                    }

                    if let regError = store.hotkeyErrors[hotkeyID] {
                        Label(regError, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .font(.callout)
                    }

                    Divider()

                    CustomHotkeyFormFields(
                        hotkey: $draft,
                        excludingEntryID: "custom.\(hotkeyID.uuidString)",
                        shortcutsList: shortcutsList
                    )

                    HStack(spacing: 12) {
                        Button("Save Changes") {
                            if store.updateCustomHotkey(draft) {
                                lastSynced = draft
                                hasExternalUpdate = false
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty || draft.action.value.trimmingCharacters(in: .whitespaces).isEmpty)

                        Button {
                            cancelTestTask()
                            isTesting = true
                            let action = draft.action
                            testTask = Task {
                                await store.run(action)
                                guard !Task.isCancelled else { return }
                                isTesting = false
                                testTask = nil
                            }
                        } label: {
                            Label(isTesting ? "Running…" : "Test Action", systemImage: "play.fill")
                        }
                        .disabled(isTesting || draft.action.value.trimmingCharacters(in: .whitespaces).isEmpty)

                        if let msg = store.lastActionMessage {
                            Text(msg)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
                .padding(20)
                .confirmationDialog(
                    "Delete Custom Hotkey?",
                    isPresented: $confirmDelete,
                    titleVisibility: .visible
                ) {
                    Button("Delete", role: .destructive) {
                        cancelTestTask()
                        store.deleteCustomHotkey(id: hotkeyID)
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Are you sure you want to delete “\(current.name.isEmpty ? "Untitled Hotkey" : current.name)”?")
                }
            }
        }
        .onAppear { sync() }
        .onDisappear { cancelTestTask() }
        .onChange(of: hotkeyID) { _, _ in
            cancelTestTask()
            store.lastActionMessage = nil
            confirmDelete = false
            sync()
        }
        .onChange(of: current) { oldValue, newValue in
            guard let newValue else { return }
            let isDirty = lastSynced.map { draft != $0 } ?? false
            if !isDirty {
                draft = newValue
                lastSynced = newValue
                hasExternalUpdate = false
            } else if let oldValue {
                var withoutEnabledOld = oldValue
                withoutEnabledOld.isEnabled = newValue.isEnabled
                if withoutEnabledOld == newValue {
                    draft.isEnabled = newValue.isEnabled
                    lastSynced?.isEnabled = newValue.isEnabled
                } else {
                    hasExternalUpdate = true
                }
            } else {
                hasExternalUpdate = true
            }
        }
        .task {
            shortcutsList = await ActionRunner.listShortcuts()
        }
    }

    private func sync() {
        if let current {
            draft = current
            lastSynced = current
        }
        hasExternalUpdate = false
    }

    private func cancelTestTask() {
        testTask?.cancel()
        testTask = nil
        isTesting = false
    }
}

struct NewCustomHotkeySheet: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    @Environment(\.dismiss) private var dismiss

    @State private var draft = CustomHotkey(
        name: "",
        combo: nil,
        action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
    )
    @State private var shortcutsList: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Custom Global Hotkey")
                .font(.title3.bold())

            CustomHotkeyFormFields(
                hotkey: $draft,
                excludingEntryID: nil,
                shortcutsList: shortcutsList
            )

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Create Hotkey") {
                    store.addCustomHotkey(draft)
                    ui.selectedEntryID = "custom.\(draft.id.uuidString)"
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty || draft.action.value.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560)
        .task {
            shortcutsList = await ActionRunner.listShortcuts()
        }
    }
}

struct CustomHotkeyFormFields: View {
    @Environment(ShortcutStore.self) private var store
    @Binding var hotkey: CustomHotkey
    let excludingEntryID: String?
    let shortcutsList: [String]

    var body: some View {
        Form {
            TextField("Name", text: $hotkey.name, prompt: Text("e.g. Open Terminal"))

            Toggle("Enabled", isOn: $hotkey.isEnabled)

            LabeledContent("Key Combination") {
                ShortcutRecorderView(
                    combo: $hotkey.combo,
                    conflictScope: nil,
                    excludingEntryID: excludingEntryID,
                    requireModifier: true,
                    allowFunctionModifier: false
                )
            }

            Picker("Action Type", selection: $hotkey.action.kind) {
                ForEach(HotkeyAction.Kind.allCases) { kind in
                    Label(kind.label, systemImage: kind.systemImage).tag(kind)
                }
            }
            .onChange(of: hotkey.action.kind) { oldKind, newKind in
                guard oldKind != newKind else { return }
                switch newKind {
                case .launchApp:
                    if !store.installedApps.contains(where: { $0.bundleID == hotkey.action.value }) {
                        hotkey.action.value = store.installedApps.first?.bundleID ?? "com.apple.finder"
                    }
                case .openURL:
                    if !hotkey.action.value.contains("://") && !hotkey.action.value.hasPrefix("/") && !hotkey.action.value.hasPrefix("~") {
                        hotkey.action.value = ""
                    }
                case .runShortcut:
                    if !shortcutsList.contains(hotkey.action.value) {
                        hotkey.action.value = shortcutsList.first ?? ""
                    }
                case .shellScript, .appleScript:
                    if oldKind != .shellScript && oldKind != .appleScript {
                        hotkey.action.value = ""
                    }
                }
            }

            switch hotkey.action.kind {
            case .launchApp:
                Picker("Application", selection: $hotkey.action.value) {
                    ForEach(store.installedApps) { app in
                        Text("\(app.name) (\(app.bundleID))").tag(app.bundleID)
                    }
                }

            case .openURL:
                LabeledContent("URL or Path") {
                    HStack {
                        TextField("https://example.com or /Applications/Notes.app", text: $hotkey.action.value)
                            .textFieldStyle(.roundedBorder)
                        Button("Choose File…") {
                            let panel = NSOpenPanel()
                            panel.canChooseFiles = true
                            panel.canChooseDirectories = true
                            if panel.runModal() == .OK, let url = panel.url {
                                hotkey.action.value = url.path
                            }
                        }
                    }
                }

            case .shellScript:
                LabeledContent("Shell Script (/bin/zsh)") {
                    TextEditor(text: $hotkey.action.value)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 90)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
                }

            case .appleScript:
                LabeledContent("AppleScript") {
                    TextEditor(text: $hotkey.action.value)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 90)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
                }

            case .runShortcut:
                if shortcutsList.isEmpty {
                    TextField("Shortcut Name", text: $hotkey.action.value)
                } else {
                    Picker("Shortcut", selection: $hotkey.action.value) {
                        ForEach(shortcutsList, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
