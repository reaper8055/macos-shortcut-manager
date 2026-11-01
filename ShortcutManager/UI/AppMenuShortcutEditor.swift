import AppKit
import SwiftUI

struct AppMenuShortcutDetailView: View {
    @Environment(ShortcutStore.self) private var store
    let entry: ShortcutEntry

    @State private var menuTitle: String = ""
    @State private var combo: KeyCombo?
    @State private var isRelaunching = false
    @State private var showMenuPicker = false

    private var domainAndTitle: (domain: String, title: String)? {
        if case .appMenu(let d, let t) = entry.source { return (d, t) }
        return nil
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
                            Task { await store.removeAppMenuShortcut(domain: info.domain, menuTitle: info.title) }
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
                            HStack {
                                TextField("Exact menu item title", text: $menuTitle)
                                    .textFieldStyle(.roundedBorder)
                                if info.domain != PreferenceDomains.global,
                                   AppRelauncher.isRunning(info.domain) {
                                    Button("Pick from Running App…") {
                                        showMenuPicker = true
                                    }
                                }
                            }
                        }

                        LabeledContent("Key Combination") {
                            ShortcutRecorderView(
                                combo: $combo,
                                conflictScope: info.domain == PreferenceDomains.global ? nil : info.domain,
                                excludingEntryID: entry.id,
                                requireModifier: false
                            )
                        }

                        HStack {
                            Button("Save Changes") {
                                guard let combo else { return }
                                Task {
                                    _ = await store.setAppMenuShortcut(
                                        domain: info.domain,
                                        menuTitle: menuTitle,
                                        combo: combo,
                                        replacing: info.title
                                    )
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(combo == nil || menuTitle.trimmingCharacters(in: .whitespaces).isEmpty)

                            if info.domain != PreferenceDomains.global && AppRelauncher.isRunning(info.domain) {
                                Button {
                                    isRelaunching = true
                                    Task {
                                        _ = await AppRelauncher.relaunch(bundleID: info.domain)
                                        isRelaunching = false
                                    }
                                } label: {
                                    Label(isRelaunching ? "Relaunching…" : "Relaunch \(entry.category)",
                                          systemImage: "arrow.clockwise")
                                }
                                .disabled(isRelaunching)
                            }
                        }
                    }
                    .formStyle(.grouped)
                }
                .padding(20)
                .sheet(isPresented: $showMenuPicker) {
                    RunningAppMenuPickerSheet(bundleID: info.domain) { pickedTitle in
                        menuTitle = pickedTitle
                    }
                }
            }
        }
        .onAppear { sync() }
        .onChange(of: entry) { _, _ in sync() }
    }

    private func sync() {
        if case .appMenu(_, let rawTitle) = entry.source {
            menuTitle = rawTitle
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
                        requireModifier: false
                    )
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Add Shortcut") {
                    guard let combo else { return }
                    let storedTitle: String
                    if useFullPath && menuTitle.contains(">") {
                        let parts = menuTitle.split(separator: ">").map { $0.trimmingCharacters(in: .whitespaces) }
                        storedTitle = AppMenuShortcutsProvider.storedTitle(path: parts)
                    } else {
                        storedTitle = menuTitle.trimmingCharacters(in: .whitespaces)
                    }
                    Task {
                        if await store.setAppMenuShortcut(domain: selectedDomain, menuTitle: storedTitle, combo: combo) {
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(combo == nil || menuTitle.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 540)
        .onAppear {
            if let initialDomain { selectedDomain = initialDomain }
        }
        .sheet(isPresented: $showMenuPicker) {
            RunningAppMenuPickerSheet(bundleID: selectedDomain) { pickedTitle in
                useFullPath = false
                menuTitle = pickedTitle
            }
        }
    }
}
