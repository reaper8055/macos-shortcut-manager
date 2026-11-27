import SwiftUI

enum AppMenuShortcutFormValidation {
    static func selectableApps(from apps: [AppInfo]) -> [AppInfo] {
        apps.filter { !MenuShortcutValidator.isProtectedDomain($0.bundleID) }
    }

    static func menuTitleValidationError(menuTitle: String, useFullPath: Bool) -> String? {
        let hasDisallowedChars = menuTitle.unicodeScalars.contains {
            CharacterSet.newlines.contains($0)
                || MenuShortcutValidator.isBidiControlScalar($0)
                || (CharacterSet.controlCharacters.contains($0) && $0.value != 0x1B)
        }
        if hasDisallowedChars {
            return "Menu item titles cannot contain line breaks or control characters."
        }
        let trimmed = menuTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parsed = AppMenuShortcutsProvider.parseUserInput(menuTitle, useFullPath: useFullPath)
        if parsed.isEmpty {
            return useFullPath
                ? "Nested menu paths cannot have empty '>' segments."
                : "Enter the exact menu item title."
        }
        do {
            _ = try MenuShortcutValidator.validateMenuTitle(parsed)
        } catch {
            return "Menu item titles cannot contain line breaks, control characters, or empty '>' segments."
        }
        return nil
    }
}

/// Shared form fields for editing or creating an app menu shortcut (`NSUserKeyEquivalents`).
struct AppMenuShortcutFormFields<Footer: View>: View {
    @Environment(ShortcutStore.self) private var store

    @Binding var domain: String
    let readOnlyTargetCategory: String?
    @Binding var menuTitle: String
    @Binding var useFullPath: Bool
    @Binding var combo: KeyCombo?
    let excludingEntryID: String?
    var menuTitlePrompt: String = "Exact menu item title"
    var pickerButtonTitle: String = "Pick from Running App…"
    var shortcutFieldLabel: String = "Key Combination"
    var autoFocusPrimaryField: Bool = false
    let recorderSession: RecorderSession?
    let onPickFromRunningApp: () -> Void
    @ViewBuilder let footer: () -> Footer
    @State private var ownedRecorderSession = RecorderSession()
    @FocusState private var isMenuTitleFocused: Bool

    private var activeRecorderSession: RecorderSession {
        recorderSession ?? ownedRecorderSession
    }

    init(
        domain: Binding<String>,
        readOnlyTargetCategory: String? = nil,
        menuTitle: Binding<String>,
        useFullPath: Binding<Bool>,
        combo: Binding<KeyCombo?>,
        excludingEntryID: String?,
        menuTitlePrompt: String = "Exact menu item title",
        pickerButtonTitle: String = "Pick from Running App…",
        shortcutFieldLabel: String = "Key Combination",
        autoFocusPrimaryField: Bool = false,
        recorderSession: RecorderSession? = nil,
        onPickFromRunningApp: @escaping () -> Void,
        @ViewBuilder footer: @escaping () -> Footer = { EmptyView() }
    ) {
        self._domain = domain
        self.readOnlyTargetCategory = readOnlyTargetCategory
        self._menuTitle = menuTitle
        self._useFullPath = useFullPath
        self._combo = combo
        self.excludingEntryID = excludingEntryID
        self.menuTitlePrompt = menuTitlePrompt
        self.pickerButtonTitle = pickerButtonTitle
        self.shortcutFieldLabel = shortcutFieldLabel
        self.autoFocusPrimaryField = autoFocusPrimaryField
        self.recorderSession = recorderSession
        self.onPickFromRunningApp = onPickFromRunningApp
        self.footer = footer
    }

    var body: some View {
        let pickerApps = AppMenuShortcutFormValidation.selectableApps(from: store.installedApps)
        let titleError = AppMenuShortcutFormValidation.menuTitleValidationError(menuTitle: menuTitle, useFullPath: useFullPath)
        Form {
            Section {
                if let readOnlyTargetCategory {
                    LabeledContent("Target Application") {
                        Text("\(readOnlyTargetCategory) (\(domain))")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Picker("Application", selection: $domain) {
                        Text("All Applications (Global)").tag(PreferenceDomains.global)
                        Divider()
                        if domain != PreferenceDomains.global,
                           !pickerApps.contains(where: { $0.bundleID == domain }) {
                            let display = InstalledApps.displayName(for: domain)
                            Text(display == domain ? domain : "\(display) (\(domain))")
                                .tag(domain)
                        }
                        ForEach(pickerApps) { app in
                            Text("\(app.name) (\(app.bundleID))").tag(app.bundleID)
                        }
                    }
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Menu Title")

                    HStack(spacing: 8) {
                        TextField(
                            "",
                            text: $menuTitle,
                            prompt: Text(useFullPath ? "File>Export>PDF…" : menuTitlePrompt)
                        )
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .focused($isMenuTitleFocused)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Menu Title")

                        if domain != PreferenceDomains.global,
                           AppRelauncher.isRunning(domain) {
                            Button(pickerButtonTitle, action: onPickFromRunningApp)
                                .fixedSize()
                        }
                    }

                    Toggle("Use nested path separated by '>' (e.g. File>Export…)", isOn: $useFullPath)
                        .toggleStyle(.checkbox)
                        .font(.caption)

                    if let titleError {
                        FormInlineCallout(severity: .error, message: titleError)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 12) {
                        Text(shortcutFieldLabel)
                        Spacer(minLength: 12)
                        ShortcutRecorderView(
                            combo: $combo,
                            conflictScope: domain == PreferenceDomains.global ? nil : domain,
                            excludingEntryID: excludingEntryID,
                            requireModifier: false,
                            allowFunctionModifier: false,
                            showInlineFeedback: false,
                            clearButtonPlacement: .leading,
                            session: activeRecorderSession,
                            isValidCombo: { candidate in
                                candidate.isEncodableForAppMenu(layout: KeyboardLayout.shared)
                                    ? nil
                                    : "This key can't be used for an app menu shortcut."
                            }
                        )
                    }

                    ShortcutRecorderFeedbackView(
                        combo: combo,
                        session: activeRecorderSession,
                        conflictScope: domain == PreferenceDomains.global ? nil : domain,
                        excludingEntryID: excludingEntryID
                    )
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
            if autoFocusPrimaryField {
                DispatchQueue.main.async {
                    isMenuTitleFocused = true
                }
            }
        }
    }
}
