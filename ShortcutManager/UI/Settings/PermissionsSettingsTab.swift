import AppKit
import SwiftUI

struct PermissionsSettingsTab: View {
    @State private var accessibilityGranted = Permissions.accessibilityGranted

    var body: some View {
        SettingsScrollContainer {
            GroupedSectionCard(
                title: "Accessibility",
                footer: "Accessibility is only needed for inspecting other apps' menu bars and the hold-⌘ cheat sheet. Custom global hotkeys use Carbon and work without any special permission."
            ) {
                GroupedCardRow(showDivider: true) {
                    HStack(spacing: 8) {
                        Image(systemName: accessibilityGranted ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(accessibilityGranted ? .green : .orange)
                            .accessibilityHidden(true)
                        Text(accessibilityGranted ? "Granted" : "Not Granted")
                            .fontWeight(.medium)
                            .accessibilityLabel("Accessibility permission: \(accessibilityGranted ? "Granted" : "Not Granted")")
                        Spacer(minLength: 12)
                        Button {
                            accessibilityGranted = Permissions.accessibilityGranted
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .fixedSize()
                        .help("Refresh status")
                        .accessibilityLabel("Refresh Accessibility status")
                    }
                }

                GroupedCardRow {
                    HStack(spacing: 10) {
                        Button("Request") {
                            accessibilityGranted = Permissions.requestAccessibility()
                        }
                        .fixedSize()
                        Button("Open System Settings") {
                            Permissions.openAccessibilitySettings()
                        }
                        .fixedSize()
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .onAppear { accessibilityGranted = Permissions.accessibilityGranted }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityGranted = Permissions.accessibilityGranted
        }
    }
}

#if DEBUG
#Preview("Permissions Settings") {
    PermissionsSettingsTab()
        .frame(width: 580, height: 480)
}
#endif
