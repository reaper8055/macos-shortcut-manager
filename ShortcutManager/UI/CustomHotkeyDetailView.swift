import SwiftUI

struct CustomHotkeyDetailView: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    let hotkey: CustomHotkey

    @State private var draft: CustomHotkey
    @State private var lastSynced: CustomHotkey
    @State private var hasExternalUpdate = false
    @State private var shortcutsList: [String] = []
    @State private var isTesting = false
    @State private var testTask: Task<Void, Never>?
    @State private var confirmDelete = false
    @State private var presentedError: PresentableError?

    init(hotkey: CustomHotkey) {
        self.hotkey = hotkey
        _draft = State(initialValue: hotkey)
        _lastSynced = State(initialValue: hotkey)
    }

    private var hotkeyID: UUID { hotkey.id }
    private var current: CustomHotkey? { store.customHotkey(id: hotkeyID) }
    private var isDirty: Bool { draft != lastSynced }

    var body: some View {
        Group {
            if let current {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 12) {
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
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                confirmDelete = true
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }

                        if hasExternalUpdate {
                            StatusBanner(
                                severity: .warning,
                                message: "This hotkey was updated externally. Reload to discard your unsaved edits.",
                                systemImage: "arrow.triangle.2.circlepath",
                                tintText: true,
                                actionTitle: "Reload",
                                action: { sync() }
                            )
                        }

                        if let regError = store.hotkeyErrors[hotkeyID] {
                            Label(regError, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(20)

                    Divider()

                    CustomHotkeyFormFields(
                        hotkey: $draft,
                        excludingEntryID: ShortcutEntry.id(forCustom: hotkeyID),
                        shortcutsList: shortcutsList
                    ) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 12) {
                                Button("Save Changes") {
                                    do {
                                        try store.updateCustomHotkey(draft)
                                        lastSynced = draft
                                        hasExternalUpdate = false
                                        ui.hasUnsavedDetailEdits = false
                                    } catch {
                                        presentedError = PresentableError(error)
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(!isDirty || !CustomHotkeyFormValidation.canSave(draft))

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
                                .disabled(isTesting || !CustomHotkeyFormValidation.canTest(draft.action))
                            }

                            if let feedback = store.lastActionFeedback,
                               feedback.hotkeyID == nil || feedback.hotkeyID == hotkeyID {
                                Label(
                                    feedback.message,
                                    systemImage: feedback.isError ? "xmark.circle.fill" : "checkmark.circle.fill"
                                )
                                .font(.caption)
                                .foregroundStyle(feedback.isError ? .red : .secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .destructiveConfirmation(
                    "Delete Custom Hotkey?",
                    isPresented: $confirmDelete,
                    confirmTitle: "Delete",
                    message: "Are you sure you want to delete “\(current.name.isEmpty ? "Untitled Hotkey" : current.name)”?"
                ) {
                    cancelTestTask()
                    ui.hasUnsavedDetailEdits = false
                    do {
                        try store.deleteCustomHotkey(id: hotkeyID)
                    } catch {
                        presentedError = PresentableError(error)
                    }
                }
            }
        }
        .onAppear { sync() }
        .onDisappear {
            cancelTestTask()
            ui.hasUnsavedDetailEdits = false
            if store.lastActionFeedback?.hotkeyID == hotkeyID {
                store.lastActionFeedback = nil
            }
        }
        .onChange(of: hotkeyID) { oldID, _ in
            cancelTestTask()
            if store.lastActionFeedback?.hotkeyID == oldID {
                store.lastActionFeedback = nil
            }
            confirmDelete = false
            sync(from: current ?? hotkey)
        }
        .onChange(of: isDirty) { _, dirty in
            ui.hasUnsavedDetailEdits = dirty
        }
        .onChange(of: ui.discardDraftNonce) { _, _ in
            sync()
        }
        .errorAlert($presentedError)
        .onChange(of: current) { oldValue, newValue in
            guard let newValue else { return }
            if !isDirty {
                draft = newValue
                lastSynced = newValue
                hasExternalUpdate = false
                ui.hasUnsavedDetailEdits = false
            } else if newValue == lastSynced {
                hasExternalUpdate = false
            } else if let oldValue {
                var withoutEnabledOld = oldValue
                withoutEnabledOld.isEnabled = newValue.isEnabled
                if withoutEnabledOld == newValue {
                    draft.isEnabled = newValue.isEnabled
                    lastSynced.isEnabled = newValue.isEnabled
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

    private func sync(from source: CustomHotkey? = nil) {
        let target = source ?? current ?? hotkey
        draft = target
        lastSynced = target
        hasExternalUpdate = false
        ui.hasUnsavedDetailEdits = false
    }

    private func cancelTestTask() {
        testTask?.cancel()
        testTask = nil
        isTesting = false
    }
}

#if DEBUG
#Preview("Custom Hotkey Detail") {
    CustomHotkeyDetailView(hotkey: PreviewFixtures.sampleCustomHotkey)
        .environment(PreviewFixtures.makeStore())
        .environment(UIState())
        .frame(width: 440, height: 520)
}
#endif
