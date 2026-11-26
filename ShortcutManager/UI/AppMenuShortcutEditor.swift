import SwiftUI

struct AppMenuShortcutDetailView: View {
    private struct RelaunchRequest: Equatable {
        let id = UUID()
        let domain: String
        let appName: String
    }

    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    let entry: ShortcutEntry

    @State private var menuTitle: String = ""
    @State private var combo: KeyCombo?
    @State private var useFullPath = false
    @State private var relaunchRequest: RelaunchRequest?
    @State private var relaunchError: String?
    @State private var showMenuPicker = false
    @State private var confirmDelete = false
    @State private var presentedError: PresentableError?

    private var domainAndTitle: (domain: String, title: String)? {
        if case .appMenu(let d, let t) = entry.source { return (d, t) }
        return nil
    }

    private var parsedMenuTitle: String {
        AppMenuShortcutsProvider.parseUserInput(menuTitle, useFullPath: useFullPath)
    }

    private var isComboEncodable: Bool {
        combo?.isEncodableForAppMenu(layout: KeyboardLayout.shared) == true
    }

    private var isRelaunching: Bool {
        relaunchRequest != nil
    }

    var body: some View {
        Group {
            if let info = domainAndTitle {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("App Menu Shortcut", systemImage: "menubar.rectangle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(entry.title)
                                .font(.title2.bold())
                            Text(entry.category)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                    .padding(20)

                    Divider()

                    AppMenuShortcutFormFields(
                        domain: .constant(info.domain),
                        readOnlyTargetCategory: entry.category,
                        menuTitle: $menuTitle,
                        useFullPath: $useFullPath,
                        combo: $combo,
                        excludingEntryID: entry.id,
                        onPickFromRunningApp: { showMenuPicker = true }
                    ) {
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                saveChangesButton(info: info)
                                relaunchButton(info: info)
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                saveChangesButton(info: info)
                                relaunchButton(info: info)
                            }
                        }

                        if let relaunchError {
                            StatusBanner(severity: .error, message: relaunchError, tintText: true)
                        }
                    }
                }
                .sheet(isPresented: $showMenuPicker) {
                    RunningAppMenuPickerSheet(bundleID: info.domain) { pickedTitle in
                        (menuTitle, useFullPath) = AppMenuShortcutsProvider.editablePath(pickedTitle)
                    }
                }
                .destructiveConfirmation(
                    "Delete App Menu Shortcut?",
                    isPresented: $confirmDelete,
                    confirmTitle: "Delete",
                    message: "This will remove the custom shortcut for “\(entry.title)” in \(entry.category)."
                ) {
                    relaunchRequest = nil
                    Task {
                        do {
                            try await store.removeAppMenuShortcut(domain: info.domain, menuTitle: info.title)
                        } catch {
                            presentedError = PresentableError(error)
                        }
                    }
                }
            }
        }
        .onAppear { sync() }
        .onChange(of: entry) { _, _ in
            relaunchRequest = nil
            relaunchError = nil
            showMenuPicker = false
            confirmDelete = false
            sync()
        }
        .task(id: relaunchRequest) {
            guard let request = relaunchRequest else { return }
            let ok = await AppRelauncher.relaunch(bundleID: request.domain)
            guard !Task.isCancelled else { return }
            if !ok {
                relaunchError = "Could not relaunch \(request.appName). Quit and reopen it manually to apply changes."
            }
            relaunchRequest = nil
        }
        .errorAlert($presentedError)
    }

    @ViewBuilder
    private func saveChangesButton(info: (domain: String, title: String)) -> some View {
        Button("Save Changes") {
            saveChanges(info: info)
        }
        .buttonStyle(.borderedProminent)
        .disabled(!isComboEncodable || parsedMenuTitle.isEmpty)
    }

    @ViewBuilder
    private func relaunchButton(info: (domain: String, title: String)) -> some View {
        if info.domain != PreferenceDomains.global && AppRelauncher.isRunning(info.domain) {
            Button {
                relaunchError = nil
                relaunchRequest = RelaunchRequest(domain: info.domain, appName: entry.category)
            } label: {
                Label(isRelaunching ? "Relaunching…" : "Relaunch \(entry.category)",
                      systemImage: "arrow.clockwise")
            }
            .disabled(isRelaunching)
        }
    }

    private func saveChanges(info: (domain: String, title: String)) {
        guard let combo, isComboEncodable else { return }
        let storedTitle = parsedMenuTitle
        guard !storedTitle.isEmpty else { return }
        let previousEntryID = entry.id
        Task {
            do {
                try await store.setAppMenuShortcut(
                    domain: info.domain,
                    menuTitle: storedTitle,
                    combo: combo,
                    replacing: info.title
                )
                if ui.selectedEntryID == previousEntryID {
                    ui.selectedEntryID = ShortcutEntry.id(forAppMenu: info.domain, title: storedTitle)
                }
            } catch {
                presentedError = PresentableError(error)
            }
        }
    }

    private func sync() {
        if case .appMenu(_, let rawTitle) = entry.source {
            (menuTitle, useFullPath) = AppMenuShortcutsProvider.editablePath(rawTitle)
        }
        combo = entry.combo
    }
}

/// Sheet for creating a brand-new App Menu shortcut.
struct NewAppMenuShortcutSheet: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let initialDomain: String?

    @State private var selectedDomain: String = PreferenceDomains.global
    @State private var menuTitle: String = ""
    @State private var combo: KeyCombo?
    @State private var useFullPath = false
    @State private var showMenuPicker = false
    @State private var errorMessage: String?

    private var parsedMenuTitle: String {
        AppMenuShortcutsProvider.parseUserInput(menuTitle, useFullPath: useFullPath)
    }

    private var isComboEncodable: Bool {
        combo?.isEncodableForAppMenu(layout: KeyboardLayout.shared) == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("New App Menu Shortcut")
                .font(.title3.bold())
                .padding(20)

            Divider()

            AppMenuShortcutFormFields(
                domain: $selectedDomain,
                menuTitle: $menuTitle,
                useFullPath: $useFullPath,
                combo: $combo,
                excludingEntryID: nil,
                menuTitlePrompt: "Exact menu item name (e.g. Zoom)",
                pickerButtonTitle: "Pick from Menu…",
                shortcutFieldLabel: "Shortcut",
                onPickFromRunningApp: { showMenuPicker = true }
            )

            if let errorMessage {
                StatusBanner(severity: .error, message: errorMessage, tintText: true)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
            }

            Divider()

            SheetFooterButtons(
                primaryTitle: "Add Shortcut",
                isPrimaryDisabled: !isComboEncodable || parsedMenuTitle.isEmpty,
                onCancel: { dismiss() },
                onPrimary: addShortcut
            )
            .padding(20)
        }
        .frame(minWidth: 480, idealWidth: 540, minHeight: 340, idealHeight: 400, maxHeight: 520)
        .onAppear {
            if let initialDomain { selectedDomain = initialDomain }
        }
        .sheet(isPresented: $showMenuPicker) {
            RunningAppMenuPickerSheet(bundleID: selectedDomain) { pickedTitle in
                (menuTitle, useFullPath) = AppMenuShortcutsProvider.editablePath(pickedTitle)
            }
        }
    }

    private func addShortcut() {
        guard let combo, isComboEncodable else { return }
        let storedTitle = parsedMenuTitle
        guard !storedTitle.isEmpty else { return }
        errorMessage = nil
        Task {
            do {
                try await store.setAppMenuShortcut(domain: selectedDomain, menuTitle: storedTitle, combo: combo)
                dismiss()
            } catch {
                errorMessage = PresentableError(error).message
            }
        }
    }
}

#if DEBUG
#Preview("App Menu Shortcut Detail") {
    AppMenuShortcutDetailView(entry: PreviewFixtures.sampleAppMenuEntry)
        .environment(PreviewFixtures.makeStore())
        .environment(UIState())
        .frame(width: 440, height: 420)
}

#Preview("New App Menu Shortcut") {
    NewAppMenuShortcutSheet(initialDomain: "com.apple.Safari")
        .environment(PreviewFixtures.makeStore())
}
#endif
