import AppKit
import SwiftUI

/// Reads a running app's menus via Accessibility so the user can pick an exact item.
struct RunningAppMenuPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let bundleID: String
    let onPick: (String) -> Void

    @State private var items: [MenuItemInfo] = []
    @State private var isLoading = true
    @State private var search = ""
    @State private var includeFullPath = false
    @State private var accessibilityGranted = Permissions.accessibilityGranted

    private var filtered: [MenuItemInfo] {
        guard !search.isEmpty else { return items }
        return items.filter { $0.displayPath.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Select a Menu Item")
                    .font(.headline)
                Spacer()
                Toggle("Store full menu path", isOn: $includeFullPath)
                    .font(.caption)
            }

            if !accessibilityGranted {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Accessibility permission is required to read another app's menu bar.",
                          systemImage: "hand.raised.fill")
                    HStack {
                        Button("Grant Accessibility Permission") {
                            Permissions.requestAccessibility()
                        }
                        Button("Refresh") {
                            Task { await loadMenuItems() }
                        }
                    }
                }
                .padding()
            } else if isLoading {
                ProgressView("Reading menu bar…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                ContentUnavailableView(
                    "No Menu Items Found",
                    systemImage: "menubar.rectangle",
                    description: Text("Make sure the application is running and has a standard menu bar.")
                )
            } else {
                TextField("Filter menu items…", text: $search)
                    .textFieldStyle(.roundedBorder)

                List(filtered) { item in
                    Button {
                        let value = includeFullPath
                            ? AppMenuShortcutsProvider.storedTitle(path: item.path)
                            : item.title
                        onPick(value)
                        dismiss()
                    } label: {
                        HStack {
                            Text(item.displayPath)
                            Spacer()
                            if let combo = item.combo {
                                Text(combo.displayString)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack {
                Spacer()
                Button("Close") { dismiss() }
            }
        }
        .padding(16)
        .frame(width: 520, height: 420)
        .task {
            await loadMenuItems()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if Permissions.accessibilityGranted && (!accessibilityGranted || items.isEmpty) {
                Task { await loadMenuItems() }
            } else {
                accessibilityGranted = Permissions.accessibilityGranted
            }
        }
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
        let loaded = await Task.detached(priority: .userInitiated) {
            AccessibilityMenuReader.readMenuItems(pid: pid, layout: layout)
        }.value
        items = loaded
        isLoading = false
    }
}
