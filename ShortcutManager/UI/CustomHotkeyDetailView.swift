import AppKit
import SwiftUI

struct CustomHotkeyDetailView: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    @Environment(\.undoManager) private var undoManager
    let hotkey: CustomHotkey
    var recorderSession: RecorderSession? = nil

    @State private var draft: CustomHotkey
    @State private var lastSynced: CustomHotkey
    @State private var hasExternalUpdate = false
    @State private var shortcutsList: [String] = []
    @State private var isTesting = false
    @State private var testTask: Task<Void, Never>?
    @State private var activeTestToken: UUID?
    @State private var confirmDelete = false
    @State private var confirmTestUnreviewed = false
    @State private var confirmEnableUnreviewed = false
    @State private var presentedError: PresentableError?
    @State private var isEditorExpanded = false
    @State private var draftValuesByKind: [HotkeyAction.Kind: String] = [:]

    init(hotkey: CustomHotkey, recorderSession: RecorderSession? = nil) {
        self.hotkey = hotkey
        self.recorderSession = recorderSession
        _draft = State(initialValue: hotkey)
        _lastSynced = State(initialValue: hotkey)
    }

    private var effectiveUndoManager: UndoManager? {
        store.undoManager ?? undoManager
    }

    private var hotkeyID: UUID { hotkey.id }
    private var current: CustomHotkey? { store.customHotkey(id: hotkeyID) }
    private var isDirty: Bool { draft != lastSynced }
    private var isUnreviewedImport: Bool { store.unreviewedImportedHotkeyIDs.contains(hotkeyID) }

    private func detailActionSummary(for action: HotkeyAction) -> String {
        let base = action.displaySummary(appName: InstalledApps.displayName(for:))
        if action.kind == .launchApp {
            let bundleID = action.value.trimmingCharacters(in: .whitespacesAndNewlines)
            let isInstalled = store.installedApps.contains(where: { $0.bundleID == bundleID })
                || InstalledApps.isInstalled(bundleID: bundleID)
            if !bundleID.isEmpty && !isInstalled {
                return "\(base) (Not Installed)"
            }
        }
        return base
    }

    var body: some View {
        Group {
            if let current {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 12) {
                        DetailHeader(
                            kindLabel: "Custom Hotkey",
                            systemImage: "bolt.fill",
                            title: current.displayName,
                            subtitle: detailActionSummary(for: current.action),
                            badge: isDirty ? .edited : nil,
                            badgeIdentifier: "detail.editedPill"
                        ) {
                            Button(role: .destructive) {
                                confirmDelete = true
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .fixedSize()
                            .keyboardShortcut(store.isRecording ? nil : KeyboardShortcut(.delete, modifiers: .command))
                        }

                        if isUnreviewedImport {
                            StatusBanner(
                                severity: .warning,
                                message: "Imported disabled by Script Guard for review.",
                                recovery: "Inspect the action below before enabling or testing it.",
                                systemImage: "exclamationmark.shield.fill",
                                actionTitle: "Mark Reviewed"
                            ) {
                                store.markImportedHotkeyReviewed(hotkeyID)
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
                            StatusBanner(severity: .error, message: regError, tintText: true)
                        }
                    }
                    .padding(20)

                    Divider()

                    if isEditorExpanded && draft.action.kind.isScript {
                        ExpandedScriptEditorPane(
                            action: $draft.action,
                            draftValuesByKind: $draftValuesByKind,
                            installedApps: store.installedApps,
                            shortcutsList: shortcutsList,
                            minEditorHeight: 200,
                            onCollapse: { isEditorExpanded = false },
                            footer: { detailFooterActions }
                        )
                    } else {
                        CustomHotkeyFormFields(
                            hotkey: $draft,
                            excludingEntryID: ShortcutEntry.id(forCustom: hotkeyID),
                            shortcutsList: shortcutsList,
                            recorderSession: recorderSession,
                            draftValuesByKind: $draftValuesByKind,
                            onExpandEditor: draft.action.kind.isScript ? { isEditorExpanded = true } : nil,
                            onInstantToggleEnabled: handleInstantToggleEnabled,
                            onInstantCommitCombo: handleInstantCommitCombo
                        ) {
                            detailFooterActions
                        }
                    }
                }
                .destructiveConfirmation(
                    "Delete Custom Hotkey?",
                    isPresented: $confirmDelete,
                    confirmTitle: "Delete",
                    message: "Are you sure you want to delete “\(current.displayName)”?"
                ) {
                    cancelTestTask()
                    presentedError = Self.performDelete(
                        id: hotkeyID,
                        store: store,
                        ui: ui,
                        undoManager: effectiveUndoManager
                    )
                }
                .confirmationDialog(
                    "Enable Imported Action?",
                    isPresented: $confirmEnableUnreviewed,
                    titleVisibility: .visible
                ) {
                    Button("Enable Hotkey") {
                        commitInstantEnabled(true, markReviewed: true)
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("“\(current.displayName)” was imported disabled by Script Guard (\(current.action.kind.label)).\n\n\(current.action.summary)\n\nEnable this hotkey now?")
                }
                .confirmationDialog(
                    "Run Imported Action?",
                    isPresented: $confirmTestUnreviewed,
                    titleVisibility: .visible
                ) {
                    Button("Run & Mark Reviewed") {
                        store.markImportedHotkeyReviewed(hotkeyID)
                        startTestAction()
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("“\(current.displayName)” was imported disabled by Script Guard.\n\n\(draft.action.summary)")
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
            confirmTestUnreviewed = false
            confirmEnableUnreviewed = false
            isEditorExpanded = false
            sync(from: current ?? hotkey)
        }
        .onChange(of: draft.action.kind) { _, newKind in
            if !newKind.isScript {
                isEditorExpanded = false
            }
        }
        .onChange(of: draft.action.value) { _, newValue in
            draftValuesByKind[draft.action.kind] = newValue
        }
        .onChange(of: isDirty) { _, dirty in
            ui.hasUnsavedDetailEdits = dirty
        }
        .onChange(of: ui.discardDraftNonce) { _, _ in
            sync()
        }
        .errorAlert($presentedError)
        .onChange(of: current) { _, newValue in
            guard let newValue else { return }
            if !isDirty {
                draft = newValue
                lastSynced = newValue
                draftValuesByKind[newValue.action.kind] = newValue.action.value
                hasExternalUpdate = false
                ui.hasUnsavedDetailEdits = false
            } else if newValue == lastSynced {
                hasExternalUpdate = false
            } else {
                var alignedLastSynced = lastSynced
                alignedLastSynced.isEnabled = newValue.isEnabled
                alignedLastSynced.combo = newValue.combo
                if alignedLastSynced == newValue {
                    draft.isEnabled = newValue.isEnabled
                    draft.combo = newValue.combo
                    lastSynced.isEnabled = newValue.isEnabled
                    lastSynced.combo = newValue.combo
                    hasExternalUpdate = false
                } else {
                    hasExternalUpdate = true
                }
            }
        }
        .task {
            shortcutsList = await ActionRunner.listShortcuts()
        }
    }

    private var detailFooterActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    saveChangesButton
                    if isDirty {
                        revertButton
                    }
                    testActionButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        saveChangesButton
                        if isDirty {
                            revertButton
                        }
                    }
                    testActionButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    saveChangesButton
                    if isDirty {
                        revertButton
                    }
                    testActionButton
                }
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

    /// "Test Draft" only when the editor holds an action that differs from what is saved.
    private var testButtonTitle: String {
        draft.action != lastSynced.action ? "Test Draft" : "Test Action"
    }

    private var saveChangesButton: some View {
        Button("Save Changes") {
            do {
                try store.updateCustomHotkey(draft, undoManager: effectiveUndoManager)
                store.markImportedHotkeyReviewed(hotkeyID)
                let committed = store.customHotkey(id: hotkeyID) ?? draft
                draft = committed
                lastSynced = committed
                hasExternalUpdate = false
                ui.hasUnsavedDetailEdits = false
            } catch {
                presentedError = PresentableError(error)
            }
        }
        .buttonStyle(.borderedProminent)
        .fixedSize()
        .disabled(!isDirty || !CustomHotkeyFormValidation.canSave(draft))
    }

    private var revertButton: some View {
        Button("Revert") {
            sync()
        }
        .fixedSize()
        .accessibilityIdentifier("detail.revert")
    }

    private func handleInstantToggleEnabled(_ newValue: Bool) {
        guard newValue != lastSynced.isEnabled else {
            draft.isEnabled = lastSynced.isEnabled
            return
        }
        if newValue && isUnreviewedImport {
            confirmEnableUnreviewed = true
            return
        }
        commitInstantEnabled(newValue, markReviewed: false)
    }

    private func commitInstantEnabled(_ newValue: Bool, markReviewed: Bool) {
        var next = lastSynced
        next.isEnabled = newValue
        do {
            try store.updateCustomHotkey(
                next,
                undoManager: effectiveUndoManager,
                actionName: newValue ? "Enable Hotkey" : "Disable Hotkey"
            )
            if markReviewed {
                store.markImportedHotkeyReviewed(hotkeyID)
            }
            draft.isEnabled = newValue
            lastSynced.isEnabled = newValue
        } catch {
            draft.isEnabled = lastSynced.isEnabled
            presentedError = PresentableError(error)
        }
    }

    private func handleInstantCommitCombo(_ newCombo: KeyCombo?) {
        guard newCombo != lastSynced.combo else {
            draft.combo = lastSynced.combo
            return
        }
        var next = lastSynced
        next.combo = newCombo
        do {
            try store.updateCustomHotkey(
                next,
                undoManager: effectiveUndoManager,
                actionName: newCombo == nil ? "Clear Shortcut" : "Change Shortcut"
            )
            draft.combo = newCombo
            lastSynced.combo = newCombo
        } catch {
            draft.combo = lastSynced.combo
            presentedError = PresentableError(error)
        }
    }

    private var testActionButton: some View {
        Button {
            if isUnreviewedImport {
                confirmTestUnreviewed = true
            } else {
                startTestAction()
            }
        } label: {
            Label(isTesting ? "Running…" : testButtonTitle, systemImage: "play.fill")
        }
        .fixedSize()
        .disabled(isTesting || !CustomHotkeyFormValidation.canTest(draft.action))
    }

    private func startTestAction() {
        cancelTestTask()
        isTesting = true
        let action = draft.action
        let targetID = hotkeyID
        let taskID = UUID()
        activeTestToken = taskID
        testTask = Task {
            await store.run(action, hotkeyID: targetID)
            guard !Task.isCancelled, activeTestToken == taskID else { return }
            isTesting = false
            testTask = nil
            activeTestToken = nil
        }
    }

    static func performDelete(
        id: UUID,
        store: ShortcutStore,
        ui: UIState,
        undoManager: UndoManager? = nil
    ) -> PresentableError? {
        do {
            try store.deleteCustomHotkey(id: id, undoManager: undoManager)
            ui.hasUnsavedDetailEdits = false
            if store.lastActionFeedback?.hotkeyID == id {
                store.lastActionFeedback = nil
            }
            return nil
        } catch {
            return PresentableError(error)
        }
    }

    private func sync(from source: CustomHotkey? = nil) {
        let target = source ?? current ?? hotkey
        draft = target
        lastSynced = target
        draftValuesByKind = [target.action.kind: target.action.value]
        hasExternalUpdate = false
        ui.hasUnsavedDetailEdits = false
    }

    private func cancelTestTask() {
        activeTestToken = nil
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
