import SwiftUI

/// Single icon + message line inside an inline form callout.
struct FormCalloutLine: View {
    let systemImage: String
    let color: Color
    let message: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: systemImage)
                .font(.caption)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            Text(message)
                .font(.caption)
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Compact, attached inline callout rendered inside a grouped Form row below its control.
struct FormInlineCallout: View {
    enum Severity {
        case info
        case warning
        case error

        var foregroundColor: Color {
            switch self {
            case .info: .secondary
            case .warning: .orange
            case .error: .red
            }
        }

        var backgroundColor: Color {
            switch self {
            case .info: DesignTokens.Surface.tint(.secondary, opacity: DesignTokens.Opacity.infoTint)
            case .warning: DesignTokens.Surface.tint(.orange, opacity: DesignTokens.Opacity.calloutTint)
            case .error: DesignTokens.Surface.tint(.red, opacity: DesignTokens.Opacity.calloutTint)
            }
        }

        var defaultSystemImage: String {
            switch self {
            case .info: "info.circle"
            case .warning: "exclamationmark.triangle.fill"
            case .error: "exclamationmark.triangle.fill"
            }
        }
    }

    let severity: Severity
    let message: String
    var systemImage: String? = nil

    var body: some View {
        FormCalloutLine(
            systemImage: systemImage ?? severity.defaultSystemImage,
            color: severity.foregroundColor,
            message: message
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(severity.backgroundColor, in: RoundedRectangle(token: DesignTokens.Radius.chip))
    }
}
