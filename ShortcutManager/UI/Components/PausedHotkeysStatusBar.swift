import SwiftUI

/// Subtle Finder-style bottom status bar shown below the shortcut list when custom global hotkeys are paused.
struct PausedHotkeysStatusBar: View {
    let onResume: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: "pause.circle.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.orange.opacity(DesignTokens.Opacity.statusIcon))
                .accessibilityHidden(true)

            Text("Custom global hotkeys are paused")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 8)

            Button("Resume", action: onResume)
                .buttonStyle(.plain)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .contentShape(Rectangle())
                .fixedSize()
                .accessibilityIdentifier("statusbar.pausedResume")
                .accessibilityLabel("Resume custom global hotkeys")
                .help("Resume custom global hotkeys")
        }
        .padding(.horizontal, 12)
        .frame(height: 26)
        .frame(maxWidth: .infinity)
        .background(DesignTokens.Surface.statusBar)
    }
}
