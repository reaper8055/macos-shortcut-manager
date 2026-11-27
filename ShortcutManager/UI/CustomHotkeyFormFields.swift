import AppKit
import SwiftUI

enum CustomHotkeyFormValidation {
    static func nameValidationError(for name: String) -> String? {
        if name.count > CustomHotkey.maxNameLength {
            return CustomHotkey.ValidationError.nameTooLong(name.count, maxLength: CustomHotkey.maxNameLength).localizedDescription
        }
        let hasInvalidScalars = !name.unicodeScalars.allSatisfy {
            !CharacterSet.controlCharacters.contains($0)
                && !CharacterSet.newlines.contains($0)
                && !MenuShortcutValidator.isBidiControlScalar($0)
        }
        if hasInvalidScalars {
            return CustomHotkey.ValidationError.invalidNameCharacters.localizedDescription
        }
        return nil
    }

    static func actionValidationError(for action: HotkeyAction) -> String? {
        if !action.value.isEmpty {
            do {
                try action.validate()
            } catch HotkeyAction.ValidationError.emptyValue {
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        guard !action.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        if action.kind == .openURL,
           case .failure(let message) = ActionRunner.validateOpenURL(action.value) {
            return message
        }
        return nil
    }

    static func canSave(_ hotkey: CustomHotkey) -> Bool {
        hotkey.isValidForSave
            && nameValidationError(for: hotkey.name) == nil
            && actionValidationError(for: hotkey.action) == nil
    }

    static func canTest(_ action: HotkeyAction) -> Bool {
        action.isValidForSave && actionValidationError(for: action) == nil
    }
}

extension HotkeyAction.Kind {
    var isScript: Bool {
        self == .shellScript || self == .appleScript
    }
}

struct CustomHotkeyFormFields<Footer: View>: View {
    @Environment(ShortcutStore.self) private var store
    @Binding var hotkey: CustomHotkey
    let excludingEntryID: String?
    let shortcutsList: [String]
    let autoFocusPrimaryField: Bool
    let isCreationMode: Bool
    let isScriptEditorFocused: Binding<Bool>?
    let recorderSession: RecorderSession?
    let externalDraftValuesByKind: Binding<[HotkeyAction.Kind: String]>?
    let onExpandEditor: (() -> Void)?
    @ViewBuilder let footer: () -> Footer
    @State private var ownedDraftValuesByKind: [HotkeyAction.Kind: String] = [:]
    @State private var didClearComboInSession = false
    @State private var ownedRecorderSession = RecorderSession()
    @FocusState private var isNameFocused: Bool

    private var activeRecorderSession: RecorderSession {
        recorderSession ?? ownedRecorderSession
    }

    init(
        hotkey: Binding<CustomHotkey>,
        excludingEntryID: String?,
        shortcutsList: [String],
        autoFocusPrimaryField: Bool = false,
        isCreationMode: Bool = false,
        isScriptEditorFocused: Binding<Bool>? = nil,
        recorderSession: RecorderSession? = nil,
        draftValuesByKind: Binding<[HotkeyAction.Kind: String]>? = nil,
        onExpandEditor: (() -> Void)? = nil,
        @ViewBuilder footer: @escaping () -> Footer = { EmptyView() }
    ) {
        self._hotkey = hotkey
        self.excludingEntryID = excludingEntryID
        self.shortcutsList = shortcutsList
        self.autoFocusPrimaryField = autoFocusPrimaryField
        self.isCreationMode = isCreationMode
        self.isScriptEditorFocused = isScriptEditorFocused
        self.recorderSession = recorderSession
        self.externalDraftValuesByKind = draftValuesByKind
        self.onExpandEditor = onExpandEditor
        self.footer = footer
    }

    static func switchActionKind(
        to newKind: HotkeyAction.Kind,
        action: inout HotkeyAction,
        draftValuesByKind: inout [HotkeyAction.Kind: String],
        installedApps: [AppInfo],
        shortcutsList: [String]
    ) {
        let oldKind = action.kind
        guard oldKind != newKind else { return }
        draftValuesByKind[oldKind] = action.value
        action.kind = newKind
        action.value = draftValuesByKind[newKind] ?? defaultActionValue(
            for: newKind,
            installedApps: installedApps,
            shortcutsList: shortcutsList
        )
    }

    static func defaultActionValue(
        for kind: HotkeyAction.Kind,
        installedApps: [AppInfo],
        shortcutsList: [String]
    ) -> String {
        switch kind {
        case .launchApp:
            installedApps.first?.bundleID ?? "com.apple.finder"
        case .openURL, .shellScript, .appleScript:
            ""
        case .runShortcut:
            shortcutsList.first ?? ""
        }
    }

    private var actionKindBinding: Binding<HotkeyAction.Kind> {
        Binding(
            get: { hotkey.action.kind },
            set: { newKind in
                var cache = externalDraftValuesByKind?.wrappedValue ?? ownedDraftValuesByKind
                Self.switchActionKind(
                    to: newKind,
                    action: &hotkey.action,
                    draftValuesByKind: &cache,
                    installedApps: store.installedApps,
                    shortcutsList: shortcutsList
                )
                if let externalDraftValuesByKind {
                    externalDraftValuesByKind.wrappedValue = cache
                } else {
                    ownedDraftValuesByKind = cache
                }
            }
        )
    }

    var body: some View {
        let nameError = CustomHotkeyFormValidation.nameValidationError(for: hotkey.name)
        let actionError = CustomHotkeyFormValidation.actionValidationError(for: hotkey.action)
        let showEmptyComboWarning = hotkey.isEnabled
            && hotkey.combo == nil
            && (!isCreationMode || didClearComboInSession)
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        Text("Name")
                        TextField("", text: $hotkey.name, prompt: Text("e.g. Open Terminal"))
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: .infinity)
                            .focused($isNameFocused)
                            .accessibilityLabel("Name")
                    }

                    if let nameError {
                        FormInlineCallout(severity: .error, message: nameError)
                    }
                }

                Toggle("Enabled", isOn: $hotkey.isEnabled)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 12) {
                        Text("Key Combination")
                        Spacer(minLength: 12)
                        ShortcutRecorderView(
                            combo: $hotkey.combo,
                            conflictScope: nil,
                            excludingEntryID: excludingEntryID,
                            requireModifier: true,
                            allowFunctionModifier: false,
                            showConflicts: hotkey.isEnabled,
                            showInlineFeedback: false,
                            clearButtonPlacement: .leading,
                            session: activeRecorderSession
                        )
                    }

                    ShortcutRecorderFeedbackView(
                        combo: hotkey.combo,
                        session: activeRecorderSession,
                        conflictScope: nil,
                        excludingEntryID: excludingEntryID,
                        showConflicts: hotkey.isEnabled
                    )

                    if showEmptyComboWarning {
                        FormInlineCallout(
                            severity: .warning,
                            message: "Key Combination is empty — this enabled hotkey won't trigger globally."
                        )
                    }
                }
            }

            Section {
                Picker("Action Type", selection: actionKindBinding) {
                    ForEach(HotkeyAction.Kind.allCases) { kind in
                        Label(kind.label, systemImage: kind.systemImage).tag(kind)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Group {
                        switch hotkey.action.kind {
                        case .launchApp:
                            let trimmedBundleID = hotkey.action.value.trimmingCharacters(in: .whitespacesAndNewlines)
                            let isAppInstalled = store.installedApps.contains(where: { $0.bundleID == trimmedBundleID })
                                || (!trimmedBundleID.isEmpty && NSWorkspace.shared.urlForApplication(withBundleIdentifier: trimmedBundleID) != nil)
                            HStack(spacing: 12) {
                                Text("Application")
                                Spacer(minLength: 12)
                                Picker("Application", selection: $hotkey.action.value) {
                                    if hotkey.action.value.isEmpty {
                                        Text("Select Application…").tag("")
                                    } else if !store.installedApps.contains(where: { $0.bundleID == hotkey.action.value }) {
                                        let display = InstalledApps.displayName(for: hotkey.action.value)
                                        let tagLabel: String = {
                                            if !isAppInstalled {
                                                return "\(hotkey.action.value) (Not Installed)"
                                            }
                                            return display == hotkey.action.value ? hotkey.action.value : "\(display) (\(hotkey.action.value))"
                                        }()
                                        Text(tagLabel)
                                            .tag(hotkey.action.value)
                                    }
                                    ForEach(store.installedApps) { app in
                                        Text("\(app.name) (\(app.bundleID))").tag(app.bundleID)
                                    }
                                }
                                .labelsHidden()
                                .accessibilityLabel("Application")
                            }
                            if !trimmedBundleID.isEmpty && !isAppInstalled && actionError == nil {
                                FormInlineCallout(
                                    severity: .info,
                                    message: "This application is not installed on this Mac."
                                )
                            }

                        case .openURL:
                            Text("URL or Path")
                            HStack(spacing: 8) {
                                TextField(
                                    "",
                                    text: $hotkey.action.value,
                                    prompt: Text("https://example.com or ~/Documents/Notes.pdf")
                                )
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .frame(maxWidth: .infinity)
                                .accessibilityLabel("URL or Path")

                                Button("Choose File…") {
                                    let panel = NSOpenPanel()
                                    panel.canChooseFiles = true
                                    panel.canChooseDirectories = true
                                    if panel.runModal() == .OK, let url = panel.url {
                                        hotkey.action.value = url.path
                                    }
                                }
                                .fixedSize()
                            }

                        case .shellScript:
                            scriptEditorBlock(
                                title: "Shell Script (/bin/zsh)",
                                accessibilityLabel: "Shell script"
                            )

                        case .appleScript:
                            scriptEditorBlock(
                                title: "AppleScript",
                                accessibilityLabel: "AppleScript"
                            )

                        case .runShortcut:
                            if shortcutsList.isEmpty {
                                HStack(spacing: 12) {
                                    Text("Shortcut Name")
                                    TextField("", text: $hotkey.action.value, prompt: Text("e.g. Morning Routine"))
                                        .labelsHidden()
                                        .multilineTextAlignment(.trailing)
                                        .frame(maxWidth: .infinity)
                                        .accessibilityLabel("Shortcut Name")
                                }
                            } else {
                                HStack(spacing: 12) {
                                    Text("Shortcut")
                                    Spacer(minLength: 12)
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
                                    .labelsHidden()
                                    .accessibilityLabel("Shortcut")
                                }
                            }
                        }
                    }
                    .id(hotkey.action.kind)

                    if let actionError {
                        FormInlineCallout(severity: .error, message: actionError)
                    }
                }
            }

            if Footer.self != EmptyView.self {
                Section {
                    footer()
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            if let externalDraftValuesByKind {
                externalDraftValuesByKind.wrappedValue[hotkey.action.kind] = hotkey.action.value
            } else {
                ownedDraftValuesByKind[hotkey.action.kind] = hotkey.action.value
            }
            if autoFocusPrimaryField {
                DispatchQueue.main.async {
                    isNameFocused = true
                }
            }
        }
        .onChange(of: hotkey.action.value) { _, newValue in
            if let externalDraftValuesByKind {
                externalDraftValuesByKind.wrappedValue[hotkey.action.kind] = newValue
            } else {
                ownedDraftValuesByKind[hotkey.action.kind] = newValue
            }
        }
        .onChange(of: hotkey.combo) { oldValue, newValue in
            if oldValue != nil && newValue == nil {
                didClearComboInSession = true
            }
        }
    }

    @ViewBuilder
    private func scriptEditorBlock(title: String, accessibilityLabel: String) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title)
                .font(.callout.weight(.medium))
            Spacer(minLength: 8)
            if let onExpandEditor {
                Button {
                    onExpandEditor()
                } label: {
                    Label("Expand Editor", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .controlSize(.small)
                .fixedSize()
            }
        }
        MonospacedScriptEditor(
            text: $hotkey.action.value,
            minHeight: 165,
            accessibilityLabel: accessibilityLabel,
            onFocusChange: { isScriptEditorFocused?.wrappedValue = $0 }
        )
    }
}

#if DEBUG
#Preview("Custom Hotkey Form Fields") {
    CustomHotkeyFormFields(
        hotkey: .constant(PreviewFixtures.sampleCustomHotkey),
        excludingEntryID: nil,
        shortcutsList: ["Morning Routine", "Toggle Focus"]
    )
    .environment(PreviewFixtures.makeStore())
    .frame(width: 520, height: 420)
}
#endif
