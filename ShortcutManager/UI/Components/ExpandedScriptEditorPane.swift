import SwiftUI

/// Full-height script editor shown when a custom hotkey's Shell / AppleScript editor is expanded.
/// Shared by `NewCustomHotkeySheet` (`minEditorHeight: 260`) and `CustomHotkeyDetailView`
/// (`minEditorHeight: 200`, with a Save / Test footer).
struct ExpandedScriptEditorPane<Footer: View>: View {
    @Binding var action: HotkeyAction
    @Binding var draftValuesByKind: [HotkeyAction.Kind: String]
    let installedApps: [AppInfo]
    let shortcutsList: [String]
    let minEditorHeight: CGFloat
    let onCollapse: () -> Void
    var onFocusChange: (@MainActor (Bool) -> Void)?
    @ViewBuilder let footer: () -> Footer

    init(
        action: Binding<HotkeyAction>,
        draftValuesByKind: Binding<[HotkeyAction.Kind: String]>,
        installedApps: [AppInfo],
        shortcutsList: [String],
        minEditorHeight: CGFloat,
        onCollapse: @escaping () -> Void,
        onFocusChange: (@MainActor (Bool) -> Void)? = nil,
        @ViewBuilder footer: @escaping () -> Footer = { EmptyView() }
    ) {
        self._action = action
        self._draftValuesByKind = draftValuesByKind
        self.installedApps = installedApps
        self.shortcutsList = shortcutsList
        self.minEditorHeight = minEditorHeight
        self.onCollapse = onCollapse
        self.onFocusChange = onFocusChange
        self.footer = footer
    }

    private var actionKindBinding: Binding<HotkeyAction.Kind> {
        Binding(
            get: { action.kind },
            set: { newKind in
                var updatedAction = action
                var cache = draftValuesByKind
                updatedAction.switchKind(
                    to: newKind,
                    draftValuesByKind: &cache,
                    installedApps: installedApps,
                    shortcutsList: shortcutsList
                )
                action = updatedAction
                draftValuesByKind = cache
            }
        )
    }

    private var isShell: Bool {
        action.kind == .shellScript
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Picker("Action Type", selection: actionKindBinding) {
                    ForEach(HotkeyAction.Kind.allCases) { kind in
                        Label(kind.label, systemImage: kind.systemImage).tag(kind)
                    }
                }
                .labelsHidden()
                .accessibilityLabel("Action Type")
                .fixedSize()

                Text(isShell ? "Shell Script (/bin/zsh)" : "AppleScript")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)

                Spacer(minLength: 8)

                Button(action: onCollapse) {
                    Label("Collapse Editor", systemImage: "arrow.down.right.and.arrow.up.left")
                }
                .controlSize(.small)
                .fixedSize()
            }

            MonospacedScriptEditor(
                text: $action.value,
                minHeight: minEditorHeight,
                expandsVertically: true,
                accessibilityLabel: isShell ? "Shell script" : "AppleScript",
                onFocusChange: onFocusChange
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let actionError = CustomHotkeyFormValidation.actionValidationError(for: action) {
                FormInlineCallout(severity: .error, message: actionError)
            }

            if Footer.self != EmptyView.self {
                Divider()

                footer()
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
