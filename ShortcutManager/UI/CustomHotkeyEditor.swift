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
    @State private var presentedError: PresentableError?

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
                            do {
                                try store.updateCustomHotkey(draft)
                                lastSynced = draft
                                hasExternalUpdate = false
                            } catch {
                                presentedError = PresentableError(error)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.action.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Button {
                            cancelTestTask()
                            isTesting = true
                            let action = draft.action
                            let targetID = hotkeyID
                            testTask = Task {
                                await store.run(action, hotkeyID: targetID)
                                guard !Task.isCancelled else { return }
                                isTesting = false
                                testTask = nil
                            }
                        } label: {
                            Label(isTesting ? "Running…" : "Test Action", systemImage: "play.fill")
                        }
                        .disabled(isTesting || draft.action.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if let feedback = store.lastActionFeedback,
                           feedback.hotkeyID == nil || feedback.hotkeyID == hotkeyID {
                            Label(
                                feedback.message,
                                systemImage: feedback.isError ? "xmark.circle.fill" : "checkmark.circle.fill"
                            )
                            .font(.caption)
                            .foregroundStyle(feedback.isError ? .red : .secondary)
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
                        do {
                            try store.deleteCustomHotkey(id: hotkeyID)
                        } catch {
                            presentedError = PresentableError(error)
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Are you sure you want to delete “\(current.name.isEmpty ? "Untitled Hotkey" : current.name)”?")
                }
            }
        }
        .onAppear { sync() }
        .onDisappear { cancelTestTask() }
        .onChange(of: hotkeyID) { oldID, _ in
            cancelTestTask()
            if store.lastActionFeedback?.hotkeyID == nil || store.lastActionFeedback?.hotkeyID == oldID {
                store.lastActionFeedback = nil
            }
            confirmDelete = false
            sync()
        }
        .errorAlert($presentedError)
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
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Custom Global Hotkey")
                .font(.title3.bold())

            CustomHotkeyFormFields(
                hotkey: $draft,
                excludingEntryID: nil,
                shortcutsList: shortcutsList
            )

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    dismiss()
                }
                Button("Create Hotkey") {
                    errorMessage = nil
                    do {
                        try store.addCustomHotkey(draft)
                        ui.selectedEntryID = "custom.\(draft.id.uuidString)"
                        dismiss()
                    } catch {
                        errorMessage = PresentableError(error).message
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.action.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
    @State private var draftValuesByKind: [HotkeyAction.Kind: String] = [:]

    private var actionKindBinding: Binding<HotkeyAction.Kind> {
        Binding(
            get: { hotkey.action.kind },
            set: { newKind in
                let oldKind = hotkey.action.kind
                guard oldKind != newKind else { return }
                draftValuesByKind[oldKind] = hotkey.action.value
                hotkey.action.kind = newKind
                hotkey.action.value = draftValuesByKind[newKind] ?? defaultValue(for: newKind)
            }
        )
    }

    private func defaultValue(for kind: HotkeyAction.Kind) -> String {
        switch kind {
        case .launchApp:
            store.installedApps.first?.bundleID ?? "com.apple.finder"
        case .openURL, .shellScript, .appleScript:
            ""
        case .runShortcut:
            shortcutsList.first ?? ""
        }
    }

    var body: some View {
        Form {
            TextField("Name", text: $hotkey.name, prompt: Text("e.g. Open Terminal"))

            Toggle("Enabled", isOn: $hotkey.isEnabled)

            LabeledContent("Key Combination") {
                VStack(alignment: .leading, spacing: 6) {
                    ShortcutRecorderView(
                        combo: $hotkey.combo,
                        conflictScope: nil,
                        excludingEntryID: excludingEntryID,
                        requireModifier: true,
                        allowFunctionModifier: false
                    )
                    if hotkey.isEnabled && hotkey.combo == nil {
                        Label("This hotkey is enabled without a key combination and won't trigger globally.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }

            Picker("Action Type", selection: actionKindBinding) {
                ForEach(HotkeyAction.Kind.allCases) { kind in
                    Label(kind.label, systemImage: kind.systemImage).tag(kind)
                }
            }

            switch hotkey.action.kind {
            case .launchApp:
                Picker("Application", selection: $hotkey.action.value) {
                    if hotkey.action.value.isEmpty {
                        Text("Select Application…").tag("")
                    } else if !store.installedApps.contains(where: { $0.bundleID == hotkey.action.value }) {
                        let display = InstalledApps.displayName(for: hotkey.action.value)
                        Text(display == hotkey.action.value ? hotkey.action.value : "\(display) (\(hotkey.action.value))")
                            .tag(hotkey.action.value)
                    }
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
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 90)
                        .padding(4)
                        .background(.background.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
                }

            case .appleScript:
                LabeledContent("AppleScript") {
                    TextEditor(text: $hotkey.action.value)
                        .font(.system(.body, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 90)
                        .padding(4)
                        .background(.background.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
                }

            case .runShortcut:
                if shortcutsList.isEmpty {
                    TextField("Shortcut Name", text: $hotkey.action.value)
                } else {
                    Picker("Shortcut", selection: $hotkey.action.value) {
                        if hotkey.action.value.isEmpty {
                            Text("Select Shortcut…").tag("")
                        } else if !shortcutsList.contains(hotkey.action.value) {
                            Text("\(hotkey.action.value) (Not Installed)").tag(hotkey.action.value)
                        }
                        ForEach(shortcutsList, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            draftValuesByKind[hotkey.action.kind] = hotkey.action.value
        }
        .onChange(of: hotkey.action.value) { _, newValue in
            draftValuesByKind[hotkey.action.kind] = newValue
        }
    }
}
