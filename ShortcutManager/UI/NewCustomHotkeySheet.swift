import SwiftUI

struct NewCustomHotkeySheet: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    @Environment(\.dismiss) private var dismiss

    @State private var draft = CustomHotkey.newDraft
    @State private var shortcutsList: [String] = []
    @State private var draftValuesByKind: [HotkeyAction.Kind: String] = [:]
    @State private var errorMessage: String?
    @State private var isCreating = false
    @State private var isScriptEditorFocused = false
    @State private var isEditorExpanded = false

    init(
        initialDraft: CustomHotkey = .newDraft,
        initialErrorMessage: String? = nil,
        initialEditorExpanded: Bool = false
    ) {
        _draft = State(initialValue: initialDraft)
        _errorMessage = State(initialValue: initialErrorMessage)
        _isEditorExpanded = State(initialValue: initialEditorExpanded)
    }

    private var isEditingMultiLineScript: Bool {
        isScriptEditorFocused && draft.action.kind.isScript
    }

    private var sheetLayoutKey: String {
        if draft.action.kind.isScript {
            return isEditorExpanded ? "expanded" : "script"
        }
        return "compact"
    }

    private var sheetPreset: SheetSizePreset {
        if draft.action.kind.isScript {
            return isEditorExpanded ? .customHotkeyExpanded : .customHotkeyScript
        }
        return .customHotkeyCompact
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("New Custom Global Hotkey")
                .font(.title3.bold())
                .padding(20)

            Divider()

            if isEditorExpanded && draft.action.kind.isScript {
                ExpandedScriptEditorPane(
                    action: $draft.action,
                    draftValuesByKind: $draftValuesByKind,
                    installedApps: store.installedApps,
                    shortcutsList: shortcutsList,
                    minEditorHeight: 260,
                    onCollapse: { isEditorExpanded = false },
                    onFocusChange: { isScriptEditorFocused = $0 }
                )
            } else {
                CustomHotkeyFormFields(
                    hotkey: $draft,
                    excludingEntryID: nil,
                    shortcutsList: shortcutsList,
                    autoFocusPrimaryField: true,
                    isCreationMode: true,
                    isScriptEditorFocused: $isScriptEditorFocused,
                    draftValuesByKind: $draftValuesByKind,
                    onExpandEditor: draft.action.kind.isScript ? { isEditorExpanded = true } : nil
                )
            }

            if let errorMessage {
                StatusBanner(severity: .error, message: errorMessage, tintText: true)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            }

            Divider()

            SheetFooterButtons(
                primaryTitle: isCreating ? "Creating…" : "Create Hotkey",
                isPrimaryDisabled: !CustomHotkeyFormValidation.canSave(draft) || isCreating,
                isBusy: isCreating,
                isSuppressingShortcuts: store.isRecording,
                isSuppressingDefaultAction: isEditingMultiLineScript,
                onCancel: { dismiss() },
                onPrimary: createHotkey
            )
            .padding(20)
        }
        .resizableSheet(sheetPreset, layoutKey: sheetLayoutKey)
        .interactiveDismissDisabled(isCreating)
        .onChange(of: draft.action.kind) { _, newKind in
            if !newKind.isScript {
                isEditorExpanded = false
            }
        }
        .onChange(of: draft.action.value) { _, newValue in
            draftValuesByKind[draft.action.kind] = newValue
        }
        .task {
            shortcutsList = await ActionRunner.listShortcuts()
        }
    }

    private func createHotkey() {
        guard !isCreating, CustomHotkeyFormValidation.canSave(draft) else { return }
        isCreating = true
        errorMessage = nil
        do {
            try store.addCustomHotkey(draft)
            let targetSidebar: SidebarItem = (ui.sidebar == .all || ui.sidebar == .custom)
                ? (ui.sidebar ?? .custom)
                : .custom
            let newID = ShortcutEntry.id(forCustom: draft.id)
            dismiss()
            ui.requestNavigate(sidebar: targetSidebar, selecting: newID, clearFilters: true)
        } catch {
            isCreating = false
            errorMessage = PresentableError(error).message
        }
    }
}

#if DEBUG
#Preview("New Custom Hotkey") {
    NewCustomHotkeySheet()
        .environment(PreviewFixtures.makeStore())
        .environment(UIState())
}
#endif
