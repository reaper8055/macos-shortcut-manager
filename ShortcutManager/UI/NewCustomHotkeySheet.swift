import SwiftUI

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
    @State private var isCreating = false
    @State private var isScriptEditorFocused = false

    init(initialErrorMessage: String? = nil) {
        _errorMessage = State(initialValue: initialErrorMessage)
    }

    private var isEditingMultiLineScript: Bool {
        isScriptEditorFocused && (draft.action.kind == .shellScript || draft.action.kind == .appleScript)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("New Custom Global Hotkey")
                .font(.title3.bold())
                .padding(20)

            Divider()

            CustomHotkeyFormFields(
                hotkey: $draft,
                excludingEntryID: nil,
                shortcutsList: shortcutsList,
                autoFocusPrimaryField: true,
                isScriptEditorFocused: $isScriptEditorFocused
            )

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
        .frame(minWidth: 500, idealWidth: 560, minHeight: 380, idealHeight: 460, maxHeight: 540)
        .interactiveDismissDisabled(isCreating)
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
