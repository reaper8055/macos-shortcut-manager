import SwiftUI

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
    let onPickFromRunningApp: () -> Void
    @ViewBuilder let footer: () -> Footer
    @FocusState private var isMenuTitleFocused: Bool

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
        self.onPickFromRunningApp = onPickFromRunningApp
        self.footer = footer
    }

    var body: some View {
        Form {
            if let readOnlyTargetCategory {
                LabeledContent("Target Application") {
                    Text("\(readOnlyTargetCategory) (\(domain))")
                        .foregroundStyle(.secondary)
                }
            } else {
                Picker("Application", selection: $domain) {
                    Text("All Applications (Global)").tag(PreferenceDomains.global)
                    Divider()
                    if domain != PreferenceDomains.global,
                       !store.installedApps.contains(where: { $0.bundleID == domain }) {
                        let display = InstalledApps.displayName(for: domain)
                        Text(display == domain ? domain : "\(display) (\(domain))")
                            .tag(domain)
                    }
                    ForEach(store.installedApps) { app in
                        Text("\(app.name) (\(app.bundleID))").tag(app.bundleID)
                    }
                }
            }

            LabeledContent("Menu Title") {
                VStack(alignment: .leading, spacing: 6) {
                    TextField(useFullPath ? "File>Export>PDF…" : menuTitlePrompt, text: $menuTitle)
                        .textFieldStyle(.roundedBorder)
                        .focused($isMenuTitleFocused)
                    Toggle("Use nested path separated by '>' (e.g. File>Export…)", isOn: $useFullPath)
                        .font(.caption)
                    if domain != PreferenceDomains.global,
                       AppRelauncher.isRunning(domain) {
                        Button(pickerButtonTitle, action: onPickFromRunningApp)
                    }
                }
            }

            LabeledContent(shortcutFieldLabel) {
                ShortcutRecorderView(
                    combo: $combo,
                    conflictScope: domain == PreferenceDomains.global ? nil : domain,
                    excludingEntryID: excludingEntryID,
                    requireModifier: false,
                    allowFunctionModifier: false,
                    isValidCombo: { candidate in
                        candidate.isEncodableForAppMenu(layout: KeyboardLayout.shared)
                            ? nil
                            : "This key can't be used for an app menu shortcut."
                    }
                )
            }

            footer()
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
