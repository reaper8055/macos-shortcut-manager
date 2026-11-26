import AppKit
import SwiftUI

/// Reads a running app's menus via Accessibility so the user can pick an exact item.
struct RunningAppMenuPickerSheet: View {
    private struct LoadKey: Equatable {
        let bundleID: String
        let nonce: Int
    }

    @Environment(\.dismiss) private var dismiss
    let bundleID: String
    let onPick: (String) -> Void

    @State private var items: [MenuItemInfo] = []
    @State private var isLoading = true
    @State private var search = ""
    @State private var selectedItemID: MenuItemInfo.ID?
    @State private var includeFullPath = false
    @State private var accessibilityGranted = Permissions.accessibilityGranted
    @State private var refreshNonce = 0
    @FocusState private var isSearchFocused: Bool

    private var filtered: [MenuItemInfo] {
        guard !search.isEmpty else { return items }
        return items.filter { $0.displayPath.localizedCaseInsensitiveContains(search) }
    }

    private var selectedItem: MenuItemInfo? {
        filtered.first { $0.id == selectedItemID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Select a Menu Item")
                    .font(.title3.bold())
                Spacer()
                Toggle("Store full menu path", isOn: $includeFullPath)
                    .font(.caption)
                    .fixedSize()
            }
            .padding(20)

            Divider()

            Group {
                if !accessibilityGranted {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Accessibility permission is required to read another app's menu bar.",
                              systemImage: "hand.raised.fill")
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button("Grant Accessibility Permission") {
                                Permissions.requestAccessibility()
                            }
                            .fixedSize()
                            Button("Refresh") {
                                refreshNonce &+= 1
                            }
                            .fixedSize()
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else if isLoading {
                    ProgressView("Reading menu bar…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if items.isEmpty {
                    ContentUnavailableView(
                        "No Menu Items Found",
                        systemImage: "menubar.rectangle",
                        description: Text("Make sure the application is running and has a standard menu bar.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("Filter menu items…", text: $search)
                            .textFieldStyle(.roundedBorder)
                            .focused($isSearchFocused)
                            .onAppear {
                                DispatchQueue.main.async {
                                    isSearchFocused = true
                                }
                            }

                        if filtered.isEmpty {
                            ContentUnavailableView.search(text: search)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            List(filtered, selection: $selectedItemID) { item in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(item.displayPath)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 8)
                                    if let combo = item.combo {
                                        Text(combo.displayString)
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .fixedSize()
                                    }
                                }
                                .tag(item.id)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) {
                                    pick(item)
                                }
                            }
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            Divider()

            SheetFooterButtons(
                primaryTitle: (accessibilityGranted && !isLoading && !items.isEmpty) ? "Select" : nil,
                isPrimaryDisabled: selectedItem == nil,
                onCancel: { dismiss() },
                onPrimary: {
                    if let selectedItem {
                        pick(selectedItem)
                    }
                }
            )
            .padding(20)
        }
        .frame(width: 520, height: 420)
        .onChange(of: search) { _, _ in
            syncSelectionToFiltered()
        }
        .task(id: LoadKey(bundleID: bundleID, nonce: refreshNonce)) {
            await loadMenuItems()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            let granted = Permissions.accessibilityGranted
            if granted && (!accessibilityGranted || (items.isEmpty && !isLoading)) {
                accessibilityGranted = true
                refreshNonce &+= 1
            } else {
                accessibilityGranted = granted
            }
        }
    }

    private func pick(_ item: MenuItemInfo) {
        let value = includeFullPath
            ? AppMenuShortcutsProvider.storedTitle(path: item.path)
            : item.title
        onPick(value)
        dismiss()
    }

    private func syncSelectionToFiltered() {
        let visible = filtered
        if let selectedItemID, visible.contains(where: { $0.id == selectedItemID }) {
            return
        }
        selectedItemID = visible.first?.id
    }

    private func loadMenuItems() async {
        accessibilityGranted = Permissions.accessibilityGranted
        guard accessibilityGranted,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
            isLoading = false
            return
        }
        isLoading = true
        let pid = app.processIdentifier
        let layout = KeyboardLayout.shared
        let worker = Task.detached(priority: .userInitiated) {
            AccessibilityMenuReader.readMenuItems(pid: pid, layout: layout)
        }
        let loaded = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled else { return }
        items = loaded
        syncSelectionToFiltered()
        isLoading = false
    }
}

#if DEBUG
#Preview("Running App Menu Picker") {
    RunningAppMenuPickerSheet(bundleID: "com.apple.Finder") { _ in }
}
#endif
