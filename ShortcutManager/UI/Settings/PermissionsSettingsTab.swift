import AppKit
import SwiftUI

struct PermissionsSettingsTab: View {
    @State private var accessibilityGranted = Permissions.accessibilityGranted

    var body: some View {
        Form {
            Section("Accessibility") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: accessibilityGranted ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(accessibilityGranted ? .green : .orange)
                            .accessibilityHidden(true)
                        Text(accessibilityGranted ? "Granted" : "Not Granted")
                            .fontWeight(.medium)
                            .accessibilityLabel("Accessibility permission: \(accessibilityGranted ? "Granted" : "Not Granted")")
                        Spacer()
                        Button {
                            accessibilityGranted = Permissions.accessibilityGranted
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .help("Refresh status")
                        .accessibilityLabel("Refresh Accessibility status")
                    }

                    HStack(spacing: 10) {
                        Button("Request") {
                            accessibilityGranted = Permissions.requestAccessibility()
                        }
                        Button("Open System Settings") {
                            Permissions.openAccessibilitySettings()
                        }
                    }
                }
                .padding(.vertical, 4)

                Text("Accessibility is only needed for inspecting other apps' menu bars and the hold-⌘ cheat sheet. Custom global hotkeys use Carbon and work without any special permission.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .onAppear { accessibilityGranted = Permissions.accessibilityGranted }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityGranted = Permissions.accessibilityGranted
        }
    }
}

#if DEBUG
#Preview("Permissions Settings") {
    PermissionsSettingsTab()
        .frame(width: 500, height: 360)
}
#endif
