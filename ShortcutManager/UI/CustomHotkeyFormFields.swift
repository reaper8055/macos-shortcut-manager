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

struct CustomHotkeyFormFields<Footer: View>: View {
    @Environment(ShortcutStore.self) private var store
    @Binding var hotkey: CustomHotkey
    let excludingEntryID: String?
    let shortcutsList: [String]
    let autoFocusPrimaryField: Bool
    let isScriptEditorFocused: Binding<Bool>?
    let recorderSession: RecorderSession?
    @ViewBuilder let footer: () -> Footer
    @State private var draftValuesByKind: [HotkeyAction.Kind: String] = [:]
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
        isScriptEditorFocused: Binding<Bool>? = nil,
        recorderSession: RecorderSession? = nil,
        @ViewBuilder footer: @escaping () -> Footer = { EmptyView() }
    ) {
        self._hotkey = hotkey
        self.excludingEntryID = excludingEntryID
        self.shortcutsList = shortcutsList
        self.autoFocusPrimaryField = autoFocusPrimaryField
        self.isScriptEditorFocused = isScriptEditorFocused
        self.recorderSession = recorderSession
        self.footer = footer
    }

    private var actionKindBinding: Binding<HotkeyAction.Kind> {
        Binding(
            get: { hotkey.action.kind },
            set: { newKind in
                let oldKind = hotkey.action.kind
                guard oldKind != newKind else { return }
                draftValuesByKind[oldKind] = hotkey.action.value
                hotkey.action.kind = newKind
                hotkey.action.value = draftValuesByKind[newKind] ?? defaultValue(for: newKind)
            }
        )
    }

    private func defaultValue(for kind: HotkeyAction.Kind) -> String {
        switch kind {
        case .launchApp:
            store.installedApps.first?.bundleID ?? "com.apple.finder"
        case .openURL, .shellScript, .appleScript:
            ""
        case .runShortcut:
            shortcutsList.first ?? ""
        }
    }

    var body: some View {
        let nameError = CustomHotkeyFormValidation.nameValidationError(for: hotkey.name)
        let actionError = CustomHotkeyFormValidation.actionValidationError(for: hotkey.action)
        Form {
            Section {
                TextField("Name", text: $hotkey.name, prompt: Text("e.g. Open Terminal"))
                    .focused($isNameFocused)

                if let nameError {
                    Label(nameError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Toggle("Enabled", isOn: $hotkey.isEnabled)

                LabeledContent("Key Combination") {
                    ShortcutRecorderView(
                        combo: $hotkey.combo,
                        conflictScope: nil,
                        excludingEntryID: excludingEntryID,
                        requireModifier: true,
                        allowFunctionModifier: false,
                        showConflicts: hotkey.isEnabled,
                        showInlineFeedback: false,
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

                if hotkey.isEnabled && hotkey.combo == nil {
                    Label("This hotkey is enabled without a key combination and won't trigger globally.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section {
                Picker("Action Type", selection: actionKindBinding) {
                    ForEach(HotkeyAction.Kind.allCases) { kind in
                        Label(kind.label, systemImage: kind.systemImage).tag(kind)
                    }
                }

                Group {
                    switch hotkey.action.kind {
                    case .launchApp:
                        let trimmedBundleID = hotkey.action.value.trimmingCharacters(in: .whitespacesAndNewlines)
                        let isAppInstalled = store.installedApps.contains(where: { $0.bundleID == trimmedBundleID })
                            || (!trimmedBundleID.isEmpty && NSWorkspace.shared.urlForApplication(withBundleIdentifier: trimmedBundleID) != nil)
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
                        if !trimmedBundleID.isEmpty && !isAppInstalled && actionError == nil {
                            Label("This application is not installed on this Mac.", systemImage: "info.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                    case .openURL:
                        LabeledContent("URL or Path") {
                            HStack(spacing: 8) {
                                TextField("https://example.com or ~/Documents/Notes.pdf", text: $hotkey.action.value)
                                    .textFieldStyle(.roundedBorder)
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
                        }

                    case .shellScript:
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Shell Script (/bin/zsh)")
                                .font(.callout)
                            MonospacedScriptEditor(
                                text: $hotkey.action.value,
                                accessibilityLabel: "Shell script",
                                onFocusChange: { isScriptEditorFocused?.wrappedValue = $0 }
                            )
                        }

                    case .appleScript:
                        VStack(alignment: .leading, spacing: 6) {
                            Text("AppleScript")
                                .font(.callout)
                            MonospacedScriptEditor(
                                text: $hotkey.action.value,
                                accessibilityLabel: "AppleScript",
                                onFocusChange: { isScriptEditorFocused?.wrappedValue = $0 }
                            )
                        }

                    case .runShortcut:
                        if shortcutsList.isEmpty {
                            TextField("Shortcut Name", text: $hotkey.action.value)
                        } else {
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
                        }
                    }
                }
                .id(hotkey.action.kind)

                if let actionError {
                    Label(actionError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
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
            draftValuesByKind[hotkey.action.kind] = hotkey.action.value
            if autoFocusPrimaryField {
                DispatchQueue.main.async {
                    isNameFocused = true
                }
            }
        }
        .onChange(of: hotkey.action.value) { _, newValue in
            draftValuesByKind[hotkey.action.kind] = newValue
        }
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
