import AppKit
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
    @State private var activeTestToken: UUID?
    @State private var confirmDelete = false
    @State private var confirmTestUnreviewed = false
    @State private var presentedError: PresentableError?
    @State private var isEditorExpanded = false
    @State private var draftValuesByKind: [HotkeyAction.Kind: String] = [:]

    init(hotkey: CustomHotkey) {
        self.hotkey = hotkey
        _draft = State(initialValue: hotkey)
        _lastSynced = State(initialValue: hotkey)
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
                || NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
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
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Label("Custom Global Hotkey", systemImage: "bolt.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(current.name.isEmpty ? "Untitled Hotkey" : current.name)
                                    .font(.title2.bold())
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(detailActionSummary(for: current.action))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Button(role: .destructive) {
                                confirmDelete = true
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .fixedSize()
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
                        expandedScriptEditorPane
                    } else {
                        CustomHotkeyFormFields(
                            hotkey: $draft,
                            excludingEntryID: ShortcutEntry.id(forCustom: hotkeyID),
                            shortcutsList: shortcutsList,
                            draftValuesByKind: $draftValuesByKind,
                            onExpandEditor: draft.action.kind.isScript ? { isEditorExpanded = true } : nil
                        ) {
                            detailFooterActions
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
                    presentedError = Self.performDelete(id: hotkeyID, store: store, ui: ui)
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
                    Text("“\(current.name.isEmpty ? "Untitled Hotkey" : current.name)” was imported disabled by Script Guard.\n\n\(draft.action.summary)")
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
        .onChange(of: current) { oldValue, newValue in
            guard let newValue else { return }
            if !isDirty {
                draft = newValue
                lastSynced = newValue
                draftValuesByKind[newValue.action.kind] = newValue.action.value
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

    private var expandedScriptEditorPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label(
                    draft.action.kind == .shellScript ? "Shell Script (/bin/zsh)" : "AppleScript",
                    systemImage: draft.action.kind.systemImage
                )
                .font(.callout.weight(.medium))

                Spacer(minLength: 8)

                Button {
                    isEditorExpanded = false
                } label: {
                    Label("Collapse Editor", systemImage: "arrow.down.right.and.arrow.up.left")
                }
                .controlSize(.small)
                .fixedSize()
            }

            MonospacedScriptEditor(
                text: $draft.action.value,
                minHeight: 200,
                expandsVertically: true,
                accessibilityLabel: draft.action.kind == .shellScript ? "Shell script" : "AppleScript"
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let actionError = CustomHotkeyFormValidation.actionValidationError(for: draft.action) {
                FormInlineCallout(severity: .error, message: actionError)
            }

            Divider()

            detailFooterActions
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var detailFooterActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    saveChangesButton
                    testActionButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    saveChangesButton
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

    private var saveChangesButton: some View {
        Button("Save Changes") {
            do {
                try store.updateCustomHotkey(draft)
                store.markImportedHotkeyReviewed(hotkeyID)
                lastSynced = draft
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

    private var testActionButton: some View {
        Button {
            if isUnreviewedImport {
                confirmTestUnreviewed = true
            } else {
                startTestAction()
            }
        } label: {
            Label(isTesting ? "Running…" : "Test Action", systemImage: "play.fill")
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

    static func performDelete(id: UUID, store: ShortcutStore, ui: UIState) -> PresentableError? {
        do {
            try store.deleteCustomHotkey(id: id)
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
