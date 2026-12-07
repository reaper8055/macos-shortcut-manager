import SwiftUI

/// Small capsule status tag shown beside a shortcut name in the main table.
struct StatusPill: View {
    enum Kind {
        /// A system shortcut that differs from the macOS default.
        case modified
        /// A guarded custom hotkey imported disabled and awaiting review.
        case review
        /// A custom hotkey that is switched off.
        case disabled
        /// A detail editor holding unsaved draft changes.
        case edited

        var title: String {
            switch self {
            case .modified: "Modified"
            case .review: "Review"
            case .disabled: "Disabled"
            case .edited: "Edited"
            }
        }

        var accessibilityText: String {
            switch self {
            case .modified: "Modified from default"
            case .review: "Imported disabled for review"
            case .disabled: "Disabled"
            case .edited: "Unsaved edits"
            }
        }

        var font: Font {
            switch self {
            case .modified, .disabled: .caption2
            case .review, .edited: .caption2.weight(.medium)
            }
        }

        var foreground: AnyShapeStyle {
            switch self {
            case .modified: AnyShapeStyle(.primary)
            case .review, .edited: AnyShapeStyle(Color.orange)
            case .disabled: AnyShapeStyle(.secondary)
            }
        }

        var background: Color {
            switch self {
            case .modified: Color.accentColor.opacity(DesignTokens.Opacity.pillFill)
            case .review, .edited: Color.orange.opacity(DesignTokens.Opacity.pillFill)
            case .disabled: Color.secondary.opacity(DesignTokens.Opacity.pillFill)
            }
        }
    }

    let kind: Kind

    var body: some View {
        Text(kind.title)
            .font(kind.font)
            .foregroundStyle(kind.foreground)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(kind.background, in: Capsule())
            .fixedSize()
            .accessibilityLabel(kind.accessibilityText)
    }
}
