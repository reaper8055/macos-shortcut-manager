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
    @State private var draftValuesByKind: [HotkeyAction.Kind: String] = [:]
    @State private var errorMessage: String?
    @State private var isCreating = false
    @State private var isScriptEditorFocused = false
    @State private var isEditorExpanded = false

    init(
        initialDraft: CustomHotkey = CustomHotkey(
            name: "",
            combo: nil,
            action: HotkeyAction(kind: .launchApp, value: "com.apple.Terminal")
        ),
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

    private var sheetMinSize: NSSize {
        if draft.action.kind.isScript {
            return isEditorExpanded
                ? NSSize(width: 640, height: 560)
                : NSSize(width: 600, height: 580)
        }
        return NSSize(width: 520, height: 380)
    }

    private var sheetIdealSize: NSSize {
        if draft.action.kind.isScript {
            return isEditorExpanded
                ? NSSize(width: 740, height: 660)
                : NSSize(width: 660, height: 620)
        }
        return NSSize(width: 560, height: 420)
    }

    private var expandedActionKindBinding: Binding<HotkeyAction.Kind> {
        Binding(
            get: { draft.action.kind },
            set: { newKind in
                CustomHotkeyFormFields<EmptyView>.switchActionKind(
                    to: newKind,
                    action: &draft.action,
                    draftValuesByKind: &draftValuesByKind,
                    installedApps: store.installedApps,
                    shortcutsList: shortcutsList
                )
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("New Custom Global Hotkey")
                .font(.title3.bold())
                .padding(20)

            Divider()

            if isEditorExpanded && draft.action.kind.isScript {
                expandedEditorContent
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
        .frame(
            minWidth: sheetMinSize.width,
            idealWidth: sheetIdealSize.width,
            maxWidth: .infinity,
            minHeight: sheetMinSize.height,
            idealHeight: sheetIdealSize.height,
            maxHeight: .infinity
        )
        .background(
            SheetWindowConfigurator(
                minSize: sheetMinSize,
                idealSize: sheetIdealSize,
                layoutKey: sheetLayoutKey
            )
        )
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

    private var expandedEditorContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Picker("Action Type", selection: expandedActionKindBinding) {
                    ForEach(HotkeyAction.Kind.allCases) { kind in
                        Label(kind.label, systemImage: kind.systemImage).tag(kind)
                    }
                }
                .labelsHidden()
                .accessibilityLabel("Action Type")
                .fixedSize()

                Text(draft.action.kind == .shellScript ? "Shell Script (/bin/zsh)" : "AppleScript")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)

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
                minHeight: 260,
                expandsVertically: true,
                accessibilityLabel: draft.action.kind == .shellScript ? "Shell script" : "AppleScript",
                onFocusChange: { isScriptEditorFocused = $0 }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let actionError = CustomHotkeyFormValidation.actionValidationError(for: draft.action) {
                FormInlineCallout(severity: .error, message: actionError)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
