import SwiftUI

/// Inline status/error banner with icon, optional recovery guidance, and optional action button.
struct StatusBanner: View {
    enum Severity {
        case info
        case warning
        case error

        var color: Color {
            switch self {
            case .info: .secondary
            case .warning: .orange
            case .error: .red
            }
        }

        var defaultSystemImage: String {
            switch self {
            case .info: "info.circle.fill"
            case .warning: "exclamationmark.triangle.fill"
            case .error: "exclamationmark.triangle.fill"
            }
        }
    }

    let severity: Severity
    let message: String
    var recovery: String? = nil
    var systemImage: String? = nil
    var cornerRadius: CGFloat = 6
    var tintText: Bool = false
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage ?? severity.defaultSystemImage)
                .foregroundStyle(severity.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(tintText ? severity.color : .primary)
                if let recovery, !recovery.isEmpty {
                    Text(recovery)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.caption)
            }
        }
        .padding(8)
        .background(severity.color.opacity(0.12), in: RoundedRectangle(cornerRadius: cornerRadius))
    }
}
