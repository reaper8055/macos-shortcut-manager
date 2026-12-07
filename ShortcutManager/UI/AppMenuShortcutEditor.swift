import SwiftUI

struct AppMenuShortcutDetailView: View {
    private struct RelaunchRequest: Equatable {
        let id = UUID()
        let domain: String
        let appName: String
    }

    private struct SyncedSnapshot: Equatable {
        let menuTitle: String
        let useFullPath: Bool
        let combo: KeyCombo?
    }

    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    @Environment(\.undoManager) private var undoManager
    let entry: ShortcutEntry

    @State private var menuTitle: String
    @State private var combo: KeyCombo?
    @State private var useFullPath: Bool
    @State private var lastSynced: SyncedSnapshot
    @State private var hasExternalUpdate = false
    @State private var isSaving = false
    @State private var isDeleting = false
    @State private var relaunchRequest: RelaunchRequest?
    @State private var relaunchError: String?
    @State private var showMenuPicker = false
    @State private var confirmDelete = false
    @State private var presentedError: PresentableError?

    init(entry: ShortcutEntry) {
        self.entry = entry
        let snapshot = Self.snapshot(for: entry)
        _menuTitle = State(initialValue: snapshot.menuTitle)
        _useFullPath = State(initialValue: snapshot.useFullPath)
        _combo = State(initialValue: snapshot.combo)
        _lastSynced = State(initialValue: snapshot)
    }

    private var effectiveUndoManager: UndoManager? {
        store.undoManager ?? undoManager
    }

    private var domainAndTitle: (domain: String, title: String)? {
        if case .appMenu(let d, let t) = entry.source { return (d, t) }
        return nil
    }

    private var liveEntry: ShortcutEntry? {
        store.entry(id: entry.id)
    }

    private var currentSnapshot: SyncedSnapshot {
        SyncedSnapshot(menuTitle: menuTitle, useFullPath: useFullPath, combo: combo)
    }

    private var isDirty: Bool {
        currentSnapshot != lastSynced
    }

    private var parsedMenuTitle: String {
        AppMenuShortcutsProvider.parseUserInput(menuTitle, useFullPath: useFullPath)
    }

    private var menuTitleValidationError: String? {
        AppMenuShortcutFormValidation.menuTitleValidationError(menuTitle: menuTitle, useFullPath: useFullPath)
    }

    private var isComboEncodable: Bool {
        combo?.isEncodableForAppMenu(layout: KeyboardLayout.shared) == true
    }

    private var isRelaunching: Bool {
        relaunchRequest != nil
    }

    private var isBusy: Bool {
        isSaving || isDeleting || isRelaunching
    }

    var body: some View {
        Group {
            if let info = domainAndTitle {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 12) {
                        DetailHeader(
                            kindLabel: "App Menu Shortcut",
                            systemImage: "menubar.rectangle",
                            title: entry.title,
                            subtitle: entry.category,
                            badge: isDirty ? .edited : nil,
                            badgeIdentifier: "detail.editedPill"
                        ) {
                            Button(role: .destructive) {
                                confirmDelete = true
                            } label: {
                                Label(isDeleting ? "Deleting…" : "Delete", systemImage: "trash")
                            }
                            .fixedSize()
                            .disabled(isBusy)
                            .keyboardShortcut(store.isRecording ? nil : KeyboardShortcut(.delete, modifiers: .command))
                        }

                        if hasExternalUpdate {
                            StatusBanner(
                                severity: .warning,
                                message: "This shortcut was updated externally. Reload to discard your unsaved edits.",
                                systemImage: "arrow.triangle.2.circlepath",
                                tintText: true,
                                actionTitle: "Reload",
                                action: { sync(from: liveEntry ?? entry) }
                            )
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
                            HStack(spacing: 8) {
                                saveChangesButton(info: info)
                                if isDirty {
                                    revertButton
                                }
                                relaunchButton(info: info)
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    saveChangesButton(info: info)
                                    if isDirty {
                                        revertButton
                                    }
                                }
                                relaunchButton(info: info)
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                saveChangesButton(info: info)
                                if isDirty {
                                    revertButton
                                }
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
                    guard !isBusy else { return }
                    relaunchRequest = nil
                    isDeleting = true
                    let targetUndo = effectiveUndoManager
                    Task {
                        defer { isDeleting = false }
                        if let error = await Self.performDelete(
                            domain: info.domain,
                            menuTitle: info.title,
                            store: store,
                            ui: ui,
                            undoManager: targetUndo
                        ) {
                            presentedError = error
                        }
                    }
                }
            }
        }
        .onAppear { sync(from: liveEntry ?? entry) }
        .onDisappear { ui.hasUnsavedDetailEdits = false }
        .onChange(of: isDirty) { _, dirty in
            ui.hasUnsavedDetailEdits = dirty
        }
        .onChange(of: ui.discardDraftNonce) { _, _ in
            sync(from: liveEntry ?? entry)
        }
        .onChange(of: entry) { oldEntry, newEntry in
            if oldEntry.id != newEntry.id {
                relaunchRequest = nil
                relaunchError = nil
                showMenuPicker = false
                confirmDelete = false
                isSaving = false
                isDeleting = false
                sync(from: newEntry)
            } else if !isSaving && !isDeleting {
                handleExternalUpdate(newEntry)
            }
        }
        .onChange(of: liveEntry) { _, newValue in
            guard let newValue, !isSaving, !isDeleting else { return }
            handleExternalUpdate(newValue)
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
        Button(isSaving ? "Saving…" : "Save Changes") {
            saveChanges(info: info)
        }
        .buttonStyle(.borderedProminent)
        .fixedSize()
        .disabled(!isDirty || !isComboEncodable || parsedMenuTitle.isEmpty || menuTitleValidationError != nil || isBusy)
    }

    private var revertButton: some View {
        Button("Revert") {
            sync(from: liveEntry ?? entry)
        }
        .fixedSize()
        .disabled(isBusy)
        .accessibilityIdentifier("detail.revert")
    }

    @ViewBuilder
    private func relaunchButton(info: (domain: String, title: String)) -> some View {
        if info.domain != PreferenceDomains.global
            && AppRelauncher.isRelaunchable(info.domain)
            && AppRelauncher.isRunning(info.domain) {
            Button {
                relaunchError = nil
                relaunchRequest = RelaunchRequest(domain: info.domain, appName: entry.category)
            } label: {
                Label(isRelaunching ? "Relaunching…" : "Relaunch \(entry.category)",
                      systemImage: "arrow.clockwise")
            }
            .fixedSize()
            .disabled(isBusy)
        }
    }

    private func saveChanges(info: (domain: String, title: String)) {
        guard !isBusy, let combo, isComboEncodable, menuTitleValidationError == nil else { return }
        let storedTitle = parsedMenuTitle
        guard !storedTitle.isEmpty else { return }
        isSaving = true
        let previousEntryID = entry.id
        let targetUndo = effectiveUndoManager
        Task {
            defer { isSaving = false }
            do {
                try await store.setAppMenuShortcut(
                    domain: info.domain,
                    menuTitle: storedTitle,
                    combo: combo,
                    replacing: info.title,
                    undoManager: targetUndo
                )
                let (savedMenuTitle, savedUseFullPath) = AppMenuShortcutsProvider.editablePath(storedTitle)
                let savedSnapshot = SyncedSnapshot(
                    menuTitle: savedMenuTitle,
                    useFullPath: savedUseFullPath,
                    combo: combo
                )
                applySnapshot(savedSnapshot)
                hasExternalUpdate = false
                ui.hasUnsavedDetailEdits = false
                let newEntryID = ShortcutEntry.id(forAppMenu: info.domain, title: storedTitle)
                if !isDeleting, ui.selectedEntryID == previousEntryID, store.entry(id: newEntryID) != nil {
                    ui.selectedEntryID = newEntryID
                }
            } catch {
                presentedError = PresentableError(error)
            }
        }
    }

    static func performDelete(
        domain: String,
        menuTitle: String,
        store: ShortcutStore,
        ui: UIState,
        undoManager: UndoManager? = nil
    ) async -> PresentableError? {
        do {
            try await store.removeAppMenuShortcut(domain: domain, menuTitle: menuTitle, undoManager: undoManager)
            ui.hasUnsavedDetailEdits = false
            return nil
        } catch {
            return PresentableError(error)
        }
    }

    private static func snapshot(for entry: ShortcutEntry) -> SyncedSnapshot {
        if case .appMenu(_, let rawTitle) = entry.source {
            let (title, fullPath) = AppMenuShortcutsProvider.editablePath(rawTitle)
            return SyncedSnapshot(menuTitle: title, useFullPath: fullPath, combo: entry.combo)
        }
        return SyncedSnapshot(menuTitle: "", useFullPath: false, combo: entry.combo)
    }

    private func applySnapshot(_ snapshot: SyncedSnapshot) {
        menuTitle = snapshot.menuTitle
        useFullPath = snapshot.useFullPath
        combo = snapshot.combo
        lastSynced = snapshot
    }

    private func handleExternalUpdate(_ newValue: ShortcutEntry) {
        let snapshot = Self.snapshot(for: newValue)
        if !isDirty {
            applySnapshot(snapshot)
            hasExternalUpdate = false
            ui.hasUnsavedDetailEdits = false
        } else if snapshot == lastSynced {
            hasExternalUpdate = false
        } else {
            hasExternalUpdate = true
        }
    }

    private func sync(from source: ShortcutEntry) {
        applySnapshot(Self.snapshot(for: source))
        hasExternalUpdate = false
        ui.hasUnsavedDetailEdits = false
    }
}

/// Sheet for creating a brand-new App Menu shortcut.
struct NewAppMenuShortcutSheet: View {
    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    @Environment(\.dismiss) private var dismiss

    let initialDomain: String?

    @State private var selectedDomain: String
    @State private var menuTitle: String = ""
    @State private var combo: KeyCombo?
    @State private var useFullPath = false
    @State private var showMenuPicker = false
    @State private var errorMessage: String?
    @State private var isSaving = false

    init(initialDomain: String?, initialErrorMessage: String? = nil) {
        self.initialDomain = initialDomain
        _selectedDomain = State(initialValue: initialDomain ?? PreferenceDomains.global)
        _errorMessage = State(initialValue: initialErrorMessage)
    }

    private var parsedMenuTitle: String {
        AppMenuShortcutsProvider.parseUserInput(menuTitle, useFullPath: useFullPath)
    }

    private var menuTitleValidationError: String? {
        AppMenuShortcutFormValidation.menuTitleValidationError(menuTitle: menuTitle, useFullPath: useFullPath)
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
                autoFocusPrimaryField: true,
                onPickFromRunningApp: { showMenuPicker = true }
            )

            if let errorMessage {
                StatusBanner(severity: .error, message: errorMessage, tintText: true)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            }

            Divider()

            SheetFooterButtons(
                primaryTitle: isSaving ? "Adding…" : "Add Shortcut",
                isPrimaryDisabled: !isComboEncodable || parsedMenuTitle.isEmpty || menuTitleValidationError != nil || isSaving,
                isBusy: isSaving,
                isSuppressingShortcuts: store.isRecording,
                onCancel: { dismiss() },
                onPrimary: addShortcut
            )
            .padding(20)
        }
        .resizableSheet(.form, layoutKey: "appMenu")
        .interactiveDismissDisabled(isSaving)
        .sheet(isPresented: $showMenuPicker) {
            RunningAppMenuPickerSheet(bundleID: selectedDomain) { pickedTitle in
                (menuTitle, useFullPath) = AppMenuShortcutsProvider.editablePath(pickedTitle)
            }
        }
    }

    private func addShortcut() {
        guard !isSaving, let combo, isComboEncodable, menuTitleValidationError == nil else { return }
        let storedTitle = parsedMenuTitle
        guard !storedTitle.isEmpty else { return }
        errorMessage = nil
        isSaving = true
        let domain = selectedDomain
        Task {
            do {
                try await store.setAppMenuShortcut(domain: domain, menuTitle: storedTitle, combo: combo)
                let targetSidebar: SidebarItem = (ui.sidebar == .all || ui.sidebar == .appMenusAll || ui.sidebar == .appMenuDomain(domain))
                    ? (ui.sidebar ?? .appMenuDomain(domain))
                    : .appMenuDomain(domain)
                let newID = ShortcutEntry.id(forAppMenu: domain, title: storedTitle)
                isSaving = false
                dismiss()
                ui.requestNavigate(sidebar: targetSidebar, selecting: newID, clearFilters: true)
            } catch {
                isSaving = false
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
        .environment(UIState())
}
#endif
