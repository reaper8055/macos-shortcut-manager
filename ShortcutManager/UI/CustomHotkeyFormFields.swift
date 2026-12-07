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
    let onInstantToggleEnabled: ((Bool) -> Void)?
    let onInstantCommitCombo: ((KeyCombo?) -> Void)?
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
        onInstantToggleEnabled: ((Bool) -> Void)? = nil,
        onInstantCommitCombo: ((KeyCombo?) -> Void)? = nil,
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
        self.onInstantToggleEnabled = onInstantToggleEnabled
        self.onInstantCommitCombo = onInstantCommitCombo
        self.footer = footer
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { hotkey.isEnabled },
            set: { newValue in
                guard newValue != hotkey.isEnabled else { return }
                if let onInstantToggleEnabled {
                    onInstantToggleEnabled(newValue)
                } else {
                    hotkey.isEnabled = newValue
                }
            }
        )
    }

    private var comboBinding: Binding<KeyCombo?> {
        Binding(
            get: { hotkey.combo },
            set: { newValue in
                if let onInstantCommitCombo {
                    onInstantCommitCombo(newValue)
                } else {
                    hotkey.combo = newValue
                }
            }
        )
    }

    private var actionKindBinding: Binding<HotkeyAction.Kind> {
        Binding(
            get: { hotkey.action.kind },
            set: { newKind in
                var cache = externalDraftValuesByKind?.wrappedValue ?? ownedDraftValuesByKind
                hotkey.action.switchKind(
                    to: newKind,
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

        Group {
            if hotkey.action.kind.isScript {
                scriptFormContent(
                    nameError: nameError,
                    actionError: actionError,
                    showEmptyComboWarning: showEmptyComboWarning
                )
            } else {
                compactFormContent(
                    nameError: nameError,
                    actionError: actionError,
                    showEmptyComboWarning: showEmptyComboWarning
                )
            }
        }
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

    // MARK: Compact Grouped Form (Non-Script Actions)

    private func compactFormContent(
        nameError: String?,
        actionError: String?,
        showEmptyComboWarning: Bool
    ) -> some View {
        Form {
            Section {
                nameRow(nameError: nameError)

                Toggle("Enabled", isOn: enabledBinding)
                    .accessibilityLabel("Enabled")
                    .accessibilityIdentifier("detail.enabledToggle")

                keyCombinationRow(showEmptyComboWarning: showEmptyComboWarning)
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
                                || InstalledApps.isInstalled(bundleID: trimmedBundleID)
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
                            VStack(alignment: .leading, spacing: 6) {
                                Text("URL or Path")
                                HStack(spacing: 8) {
                                    BezeledTextField(
                                        text: $hotkey.action.value,
                                        placeholder: "https://example.com or ~/Documents/Notes.pdf",
                                        accessibilityLabel: "URL or Path"
                                    )
                                    .frame(maxWidth: .infinity)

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
                            }

                        case .shellScript, .appleScript:
                            EmptyView()

                        case .runShortcut:
                            if shortcutsList.isEmpty {
                                HStack(spacing: 12) {
                                    Text("Shortcut Name")
                                    TextField("", text: $hotkey.action.value, prompt: Text(verbatim: "e.g. Morning Routine").foregroundStyle(.tertiary))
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
    }

    // MARK: Flex-Stretching Form (Script Actions)

    private func scriptFormContent(
        nameError: String?,
        actionError: String?,
        showEmptyComboWarning: Bool
    ) -> some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    GroupedSectionCard {
                        GroupedCardRow(showDivider: true) {
                            nameRow(nameError: nameError, usesPlainTextFieldStyle: true)
                        }

                        GroupedToggleRow(
                            title: "Enabled",
                            isOn: enabledBinding,
                            showDivider: true
                        )

                        GroupedCardRow(showDivider: false) {
                            keyCombinationRow(showEmptyComboWarning: showEmptyComboWarning)
                        }
                    }

                    GroupedSectionCard(fillsHeight: true) {
                        GroupedCardRow(showDivider: true) {
                            HStack(spacing: 12) {
                                Text("Action Type")
                                Spacer(minLength: 12)
                                Picker("Action Type", selection: actionKindBinding) {
                                    ForEach(HotkeyAction.Kind.allCases) { kind in
                                        Label(kind.label, systemImage: kind.systemImage).tag(kind)
                                    }
                                }
                                .labelsHidden()
                                .fixedSize()
                                .accessibilityLabel("Action Type")
                            }
                        }

                        GroupedCardRow(showDivider: false, fillsHeight: true) {
                            VStack(alignment: .leading, spacing: 8) {
                                scriptEditorBlock(
                                    title: hotkey.action.kind == .shellScript ? "Shell Script (/bin/zsh)" : "AppleScript",
                                    accessibilityLabel: hotkey.action.kind == .shellScript ? "Shell script" : "AppleScript",
                                    expandsVertically: true
                                )

                                if let actionError {
                                    FormInlineCallout(severity: .error, message: actionError)
                                }
                            }
                            .id(hotkey.action.kind)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    }

                    if Footer.self != EmptyView.self {
                        GroupedSectionCard {
                            GroupedCardRow {
                                footer()
                            }
                        }
                    }
                }
                .padding(20)
                .frame(
                    minWidth: max(proxy.size.width, 0),
                    maxWidth: max(proxy.size.width, 0),
                    minHeight: max(proxy.size.height, 0),
                    alignment: .topLeading
                )
            }
        }
    }

    // MARK: Shared Row Builders

    private func nameRow(nameError: String?, usesPlainTextFieldStyle: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text("Name")
                nameField(usesPlainTextFieldStyle: usesPlainTextFieldStyle)
            }

            if let nameError {
                FormInlineCallout(severity: .error, message: nameError)
            }
        }
    }

    @ViewBuilder
    private func nameField(usesPlainTextFieldStyle: Bool) -> some View {
        let base = TextField(
            "",
            text: $hotkey.name,
            prompt: Text(verbatim: "e.g. Open Terminal").foregroundStyle(.tertiary)
        )
        .labelsHidden()
        .multilineTextAlignment(.trailing)
        .frame(maxWidth: .infinity)
        .focused($isNameFocused)
        .accessibilityLabel("Name")

        if usesPlainTextFieldStyle {
            base.textFieldStyle(.plain)
        } else {
            base
        }
    }

    private func keyCombinationRow(showEmptyComboWarning: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                Text("Key Combination")
                Spacer(minLength: 12)
                ShortcutRecorderView(
                    combo: comboBinding,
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

    @ViewBuilder
    private func scriptEditorBlock(
        title: String,
        accessibilityLabel: String,
        expandsVertically: Bool = false
    ) -> some View {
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
            expandsVertically: expandsVertically,
            accessibilityLabel: accessibilityLabel,
            onFocusChange: { isScriptEditorFocused?.wrappedValue = $0 }
        )
        .frame(maxWidth: .infinity, maxHeight: expandsVertically ? .infinity : nil)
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
