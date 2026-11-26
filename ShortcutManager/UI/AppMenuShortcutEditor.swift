import AppKit
import SwiftUI

struct AppMenuShortcutDetailView: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    let entry: ShortcutEntry

    @State private var menuTitle: String = ""
    @State private var combo: KeyCombo?
    @State private var useFullPath = false
    @State private var isRelaunching = false
    @State private var relaunchTask: Task<Void, Never>?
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
        combo?.userKeyEquivalent(layout: KeyboardLayout.shared) != nil
    }

    var body: some View {
        ScrollView {
            if let info = domainAndTitle {
                VStack(alignment: .leading, spacing: 20) {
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

                    Divider()

                    Form {
                        LabeledContent("Target Application") {
                            Text("\(entry.category) (\(info.domain))")
                                .foregroundStyle(.secondary)
                        }

                        LabeledContent("Menu Title") {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    TextField(useFullPath ? "File>Export>PDF…" : "Exact menu item title", text: $menuTitle)
                                        .textFieldStyle(.roundedBorder)
                                    if info.domain != PreferenceDomains.global,
                                       AppRelauncher.isRunning(info.domain) {
                                        Button("Pick from Running App…") {
                                            showMenuPicker = true
                                        }
                                    }
                                }
                                Toggle("Use nested path separated by '>' (e.g. File>Export…)", isOn: $useFullPath)
                                    .font(.caption)
                            }
                        }

                        LabeledContent("Key Combination") {
                            ShortcutRecorderView(
                                combo: $combo,
                                conflictScope: info.domain == PreferenceDomains.global ? nil : info.domain,
                                excludingEntryID: entry.id,
                                requireModifier: false,
                                allowFunctionModifier: false,
                                isValidCombo: { candidate in
                                    candidate.userKeyEquivalent(layout: KeyboardLayout.shared) != nil
                                        ? nil
                                        : "This key can't be used for an app menu shortcut."
                                }
                            )
                        }

                        HStack {
                            Button("Save Changes") {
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
                                            ui.selectedEntryID = "menu.\(info.domain).\(storedTitle)"
                                        }
                                    } catch {
                                        presentedError = PresentableError(error)
                                    }
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(!isComboEncodable || parsedMenuTitle.isEmpty)

                            if info.domain != PreferenceDomains.global && AppRelauncher.isRunning(info.domain) {
                                Button {
                                    cancelRelaunchTask()
                                    relaunchError = nil
                                    isRelaunching = true
                                    let domain = info.domain
                                    let appName = entry.category
                                    relaunchTask = Task {
                                        let ok = await AppRelauncher.relaunch(bundleID: domain)
                                        guard !Task.isCancelled else { return }
                                        isRelaunching = false
                                        relaunchTask = nil
                                        if !ok {
                                            relaunchError = "Could not relaunch \(appName). Quit and reopen it manually to apply changes."
                                        }
                                    }
                                } label: {
                                    Label(isRelaunching ? "Relaunching…" : "Relaunch \(entry.category)",
                                          systemImage: "arrow.clockwise")
                                }
                                .disabled(isRelaunching)
                            }
                        }

                        if let relaunchError {
                            Label(relaunchError, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                    .formStyle(.grouped)
                }
                .padding(20)
                .sheet(isPresented: $showMenuPicker) {
                    RunningAppMenuPickerSheet(bundleID: info.domain) { pickedTitle in
                        (menuTitle, useFullPath) = AppMenuShortcutsProvider.editablePath(pickedTitle)
                    }
                }
                .confirmationDialog(
                    "Delete App Menu Shortcut?",
                    isPresented: $confirmDelete,
                    titleVisibility: .visible
                ) {
                    Button("Delete", role: .destructive) {
                        cancelRelaunchTask()
                        Task {
                            do {
                                try await store.removeAppMenuShortcut(domain: info.domain, menuTitle: info.title)
                            } catch {
                                presentedError = PresentableError(error)
                            }
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This will remove the custom shortcut for “\(entry.title)” in \(entry.category).")
                }
            }
        }
        .onAppear { sync() }
        .onDisappear { cancelRelaunchTask() }
        .onChange(of: entry) { _, _ in
            cancelRelaunchTask()
            relaunchError = nil
            showMenuPicker = false
            confirmDelete = false
            sync()
        }
        .errorAlert($presentedError)
    }

    private func sync() {
        if case .appMenu(_, let rawTitle) = entry.source {
            (menuTitle, useFullPath) = AppMenuShortcutsProvider.editablePath(rawTitle)
        }
        combo = entry.combo
    }

    private func cancelRelaunchTask() {
        relaunchTask?.cancel()
        relaunchTask = nil
        isRelaunching = false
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

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New App Menu Shortcut")
                .font(.title3.bold())

            Form {
                Picker("Application", selection: $selectedDomain) {
                    Text("All Applications (Global)").tag(PreferenceDomains.global)
                    Divider()
                    ForEach(store.installedApps) { app in
                        Text("\(app.name) (\(app.bundleID))").tag(app.bundleID)
                    }
                }

                LabeledContent("Menu Title") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            TextField(useFullPath ? "File>Export>PDF…" : "Exact menu item name (e.g. Zoom)", text: $menuTitle)
                                .textFieldStyle(.roundedBorder)
                            if selectedDomain != PreferenceDomains.global,
                               AppRelauncher.isRunning(selectedDomain) {
                                Button("Pick from Menu…") {
                                    showMenuPicker = true
                                }
                            }
                        }
                        Toggle("Use nested path separated by '>' (e.g. File>Export…)", isOn: $useFullPath)
                            .font(.caption)
                    }
                }

                LabeledContent("Shortcut") {
                    ShortcutRecorderView(
                        combo: $combo,
                        conflictScope: selectedDomain == PreferenceDomains.global ? nil : selectedDomain,
                        excludingEntryID: nil,
                        requireModifier: false,
                        allowFunctionModifier: false,
                        isValidCombo: { candidate in
                            candidate.userKeyEquivalent(layout: KeyboardLayout.shared) != nil
                                ? nil
                                : "This key can't be used for an app menu shortcut."
                        }
                    )
                }
            }
            .formStyle(.grouped)

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    dismiss()
                }
                Button("Add Shortcut") {
                    guard let combo, combo.userKeyEquivalent(layout: KeyboardLayout.shared) != nil else { return }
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
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(combo?.userKeyEquivalent(layout: KeyboardLayout.shared) == nil || parsedMenuTitle.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 540)
        .onAppear {
            if let initialDomain { selectedDomain = initialDomain }
        }
        .sheet(isPresented: $showMenuPicker) {
            RunningAppMenuPickerSheet(bundleID: selectedDomain) { pickedTitle in
                (menuTitle, useFullPath) = AppMenuShortcutsProvider.editablePath(pickedTitle)
            }
        }
    }
}
