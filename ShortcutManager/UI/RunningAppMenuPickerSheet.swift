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
    @State private var loadTask: Task<Void, Never>?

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
                            startLoading()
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
        .onAppear {
            startLoading()
        }
        .onDisappear {
            loadTask?.cancel()
            loadTask = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            let granted = Permissions.accessibilityGranted
            if granted && (!accessibilityGranted || (items.isEmpty && loadTask == nil)) {
                startLoading()
            } else {
                accessibilityGranted = granted
            }
        }
    }

    private func startLoading() {
        loadTask?.cancel()
        accessibilityGranted = Permissions.accessibilityGranted
        guard accessibilityGranted,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
            loadTask = nil
            isLoading = false
            return
        }
        isLoading = true
        let pid = app.processIdentifier
        let layout = KeyboardLayout.shared
        loadTask = Task {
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
            isLoading = false
            loadTask = nil
        }
    }
}
