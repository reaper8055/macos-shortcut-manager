import SwiftUI

/// Popover facet chip (State / Source). The Omnibox `Key` and `Filter` bar buttons are deliberately
/// *not* built on this: they are fixed-size (`72x24` / `74x24`) so the bar never shifts.
struct FilterChipButton: View {
    let title: String
    let isSelected: Bool
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    DesignTokens.Surface.chip(isSelected: isSelected),
                    in: RoundedRectangle(token: DesignTokens.Radius.chip)
                )
                .overlay(
                    RoundedRectangle(token: DesignTokens.Radius.chip)
                        .strokeBorder(DesignTokens.Border.chip(isSelected: isSelected), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
