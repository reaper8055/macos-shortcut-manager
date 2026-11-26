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
                StatusBanner(severity: .error, message: errorMessage, tintText: true)
            }

            SheetFooterButtons(
                primaryTitle: "Create Hotkey",
                isPrimaryDisabled: !draft.isValidForSave,
                onCancel: { dismiss() },
                onPrimary: createHotkey
            )
        }
        .padding(20)
        .frame(width: 560)
        .task {
            shortcutsList = await ActionRunner.listShortcuts()
        }
    }

    private func createHotkey() {
        errorMessage = nil
        do {
            try store.addCustomHotkey(draft)
            ui.selectedEntryID = ShortcutEntry.id(forCustom: draft.id)
            dismiss()
        } catch {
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
