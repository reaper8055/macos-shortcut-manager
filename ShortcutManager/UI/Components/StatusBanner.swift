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

        var accessibilityPrefix: String {
            switch self {
            case .info: ""
            case .warning: "Warning: "
            case .error: "Error: "
            }
        }
    }

    let severity: Severity
    let message: String
    var recovery: String? = nil
    var systemImage: String? = nil
    var cornerRadius: CGFloat = DesignTokens.Radius.chip
    var tintText: Bool = false
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    private var accessibilityText: String {
        let base = if let recovery, !recovery.isEmpty {
            "\(message) \(recovery)"
        } else {
            message
        }
        return "\(severity.accessibilityPrefix)\(base)"
    }

    private var hasRecovery: Bool {
        guard let recovery else { return false }
        return !recovery.isEmpty
    }

    var body: some View {
        HStack(alignment: hasRecovery ? .firstTextBaseline : .firstTextBaseline, spacing: 8) {
            Image(systemName: systemImage ?? severity.defaultSystemImage)
                .font(.caption)
                .imageScale(.small)
                .foregroundStyle(severity.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(tintText ? severity.color : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let recovery, !recovery.isEmpty {
                    Text(recovery)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityText)
            Spacer(minLength: 4)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .controlSize(.small)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            DesignTokens.Surface.tint(severity.color),
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        )
    }
}
