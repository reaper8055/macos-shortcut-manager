import AppKit
import SwiftUI

struct CustomHotkeyFormFields<Footer: View>: View {
    @Environment(ShortcutStore.self) private var store
    @Binding var hotkey: CustomHotkey
    let excludingEntryID: String?
    let shortcutsList: [String]
    let autoFocusPrimaryField: Bool
    @ViewBuilder let footer: () -> Footer
    @State private var draftValuesByKind: [HotkeyAction.Kind: String] = [:]
    @FocusState private var isNameFocused: Bool

    init(
        hotkey: Binding<CustomHotkey>,
        excludingEntryID: String?,
        shortcutsList: [String],
        autoFocusPrimaryField: Bool = false,
        @ViewBuilder footer: @escaping () -> Footer = { EmptyView() }
    ) {
        self._hotkey = hotkey
        self.excludingEntryID = excludingEntryID
        self.shortcutsList = shortcutsList
        self.autoFocusPrimaryField = autoFocusPrimaryField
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
        Form {
            TextField("Name", text: $hotkey.name, prompt: Text("e.g. Open Terminal"))
                .focused($isNameFocused)

            Toggle("Enabled", isOn: $hotkey.isEnabled)

            LabeledContent("Key Combination") {
                VStack(alignment: .leading, spacing: 6) {
                    ShortcutRecorderView(
                        combo: $hotkey.combo,
                        conflictScope: nil,
                        excludingEntryID: excludingEntryID,
                        requireModifier: true,
                        allowFunctionModifier: false,
                        showConflicts: hotkey.isEnabled
                    )
                    if hotkey.isEnabled && hotkey.combo == nil {
                        Label("This hotkey is enabled without a key combination and won't trigger globally.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }

            Picker("Action Type", selection: actionKindBinding) {
                ForEach(HotkeyAction.Kind.allCases) { kind in
                    Label(kind.label, systemImage: kind.systemImage).tag(kind)
                }
            }

            Group {
                switch hotkey.action.kind {
                case .launchApp:
                    Picker("Application", selection: $hotkey.action.value) {
                        if hotkey.action.value.isEmpty {
                            Text("Select Application…").tag("")
                        } else if !store.installedApps.contains(where: { $0.bundleID == hotkey.action.value }) {
                            let display = InstalledApps.displayName(for: hotkey.action.value)
                            Text(display == hotkey.action.value ? hotkey.action.value : "\(display) (\(hotkey.action.value))")
                                .tag(hotkey.action.value)
                        }
                        ForEach(store.installedApps) { app in
                            Text("\(app.name) (\(app.bundleID))").tag(app.bundleID)
                        }
                    }

                case .openURL:
                    LabeledContent("URL or Path") {
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("https://example.com or /Applications/Notes.app", text: $hotkey.action.value)
                                .textFieldStyle(.roundedBorder)
                            Button("Choose File…") {
                                let panel = NSOpenPanel()
                                panel.canChooseFiles = true
                                panel.canChooseDirectories = true
                                if panel.runModal() == .OK, let url = panel.url {
                                    hotkey.action.value = url.path
                                }
                            }
                        }
                    }

                case .shellScript:
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Shell Script (/bin/zsh)")
                            .font(.callout)
                        MonospacedScriptEditor(text: $hotkey.action.value)
                    }

                case .appleScript:
                    VStack(alignment: .leading, spacing: 6) {
                        Text("AppleScript")
                            .font(.callout)
                        MonospacedScriptEditor(text: $hotkey.action.value)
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

            footer()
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
