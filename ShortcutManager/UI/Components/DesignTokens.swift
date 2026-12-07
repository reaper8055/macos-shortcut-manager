import SwiftUI

/// Central design vocabulary: corner radii, opacity steps, surface / border helpers and the
/// Option B amber `Clear` pill palette. Values mirror the literals previously scattered through
/// the views, so adopting a token never changes how a control looks.
enum DesignTokens {
    // MARK: Radius

    /// Corner radii. Always render with `.continuous` via `RoundedRectangle(token:)`.
    enum Radius {
        /// Inline count badges inside rows.
        static let micro: CGFloat = 4
        /// Chips, bar buttons, selected-row highlight, code wells.
        static let chip: CGFloat = 6
        /// Full-width popover toggle rows and empty-state wells.
        static let control: CGFloat = 7
        /// Omnibox container.
        static let omnibox: CGFloat = 8
        /// Inline banners and callouts.
        static let banner: CGFloat = 8
        /// Grouped settings cards and selectable tiles.
        static let card: CGFloat = 10
        /// Cheat Sheet HUD.
        static let hud: CGFloat = 16
    }

    // MARK: Opacity

    /// Named opacity steps. Each constant keeps the exact literal it replaced.
    enum Opacity {
        // Neutral washes (applied to `Color.primary`).
        static let statusBarFill: Double = 0.025
        static let footerFill: Double = 0.03
        static let emptyStateFill: Double = 0.035
        static let cardFill: Double = 0.04
        static let controlFill: Double = 0.05
        static let badgeFill: Double = 0.07

        // Neutral strokes.
        static let hairlineBorder: Double = 0.08
        static let cardBorder: Double = 0.09
        static let chipBorder: Double = 0.10
        static let controlBorder: Double = 0.14

        // Tints (accent / semantic colours).
        static let infoTint: Double = 0.08
        static let calloutTint: Double = 0.10
        static let bannerTint: Double = 0.12
        static let selectedRowFill: Double = 0.12
        static let activeFill: Double = 0.14
        static let pillFill: Double = 0.15
        static let selectedChipFill: Double = 0.16
        static let focusedFill: Double = 0.18
        static let activeBorder: Double = 0.45
        static let selectedChipBorder: Double = 0.5
        static let focusRing: Double = 0.85

        // Content emphasis.
        static let dimmedRow: Double = 0.65
        static let softDivider: Double = 0.55
        static let statusIcon: Double = 0.8
    }

    // MARK: Surface

    /// Fill helpers for neutral and accent surfaces.
    enum Surface {
        static var statusBar: Color { Color.primary.opacity(Opacity.statusBarFill) }
        static var footer: Color { Color.primary.opacity(Opacity.footerFill) }
        static var emptyState: Color { Color.primary.opacity(Opacity.emptyStateFill) }
        static var card: Color { Color.primary.opacity(Opacity.cardFill) }
        static var control: Color { Color.primary.opacity(Opacity.controlFill) }
        static var badge: Color { Color.primary.opacity(Opacity.badgeFill) }
        static var omnibox: Color { Color(nsColor: .controlBackgroundColor) }

        /// Idle neutral vs. accent-tinted fill for toolbar-style controls (`Key`, `Filter`, `Modified`).
        static func activeControl(_ isActive: Bool) -> Color {
            isActive ? Color.accentColor.opacity(Opacity.activeFill) : control
        }

        /// Idle neutral vs. accent-tinted fill for popover facet chips.
        static func chip(isSelected: Bool) -> Color {
            isSelected ? Color.accentColor.opacity(Opacity.selectedChipFill) : control
        }

        /// Selected-row highlight inside the category directory list.
        static func row(isSelected: Bool) -> Color {
            isSelected ? Color.accentColor.opacity(Opacity.selectedRowFill) : Color.clear
        }

        /// Inline count badge fill inside category rows.
        static func countBadge(isSelected: Bool) -> Color {
            isSelected ? Color.accentColor.opacity(Opacity.selectedChipFill) : badge
        }

        /// Soft semantic wash used by banners and import / backup tags.
        static func tint(_ color: Color, opacity: Double = Opacity.bannerTint) -> Color {
            color.opacity(opacity)
        }
    }

    // MARK: Border

    /// Stroke helpers.
    enum Border {
        static var card: Color { Color.primary.opacity(Opacity.cardBorder) }
        static var control: Color { Color.primary.opacity(Opacity.controlBorder) }
        static var chip: Color { Color.primary.opacity(Opacity.chipBorder) }
        static var hairline: Color { Color.primary.opacity(Opacity.hairlineBorder) }

        /// Idle neutral vs. accent stroke for toolbar-style controls.
        static func activeControl(_ isActive: Bool) -> Color {
            isActive ? Color.accentColor.opacity(Opacity.activeBorder) : control
        }

        /// Idle neutral vs. accent stroke for popover facet chips.
        static func chip(isSelected: Bool) -> Color {
            isSelected ? Color.accentColor.opacity(Opacity.selectedChipBorder) : chip
        }

        /// Omnibox container outline (accent while focused or recording).
        static func omnibox(isFocused: Bool) -> Color {
            isFocused ? Color.accentColor.opacity(Opacity.focusRing) : control
        }
    }

    // MARK: Clear pill (Option B amber)

    /// Adaptive WCAG-AA cautionary amber palette for the Omnibox `[ × Clear ]` micro-pill.
    enum ClearPill {
        /// #FFD60A (Apple systemYellow, ~10.8:1 contrast on dark controlBackgroundColor).
        private static let darkBase = Color(red: 1.0, green: 214.0 / 255.0, blue: 10.0 / 255.0)
        /// #B45309 (WCAG-AA darkened amber / ochre, ~5.0:1 contrast on light controlBackgroundColor).
        private static let lightForeground = Color(red: 180.0 / 255.0, green: 83.0 / 255.0, blue: 9.0 / 255.0)
        private static let lightFillBase = Color(red: 245.0 / 255.0, green: 158.0 / 255.0, blue: 11.0 / 255.0)
        private static let lightStrokeBase = Color(red: 217.0 / 255.0, green: 119.0 / 255.0, blue: 6.0 / 255.0)

        static func foreground(for scheme: ColorScheme) -> Color {
            scheme == .dark ? darkBase : lightForeground
        }

        static func fill(for scheme: ColorScheme, isHovered: Bool) -> Color {
            if scheme == .dark {
                return darkBase.opacity(isHovered ? 0.24 : 0.14)
            }
            return lightFillBase.opacity(isHovered ? 0.22 : 0.14)
        }

        static func stroke(for scheme: ColorScheme, isHovered: Bool) -> Color {
            if scheme == .dark {
                return darkBase.opacity(isHovered ? 0.55 : 0.38)
            }
            return lightStrokeBase.opacity(isHovered ? 0.55 : 0.36)
        }
    }
}

extension RoundedRectangle {
    /// Continuous-corner rounded rectangle for a `DesignTokens.Radius` value.
    init(token radius: CGFloat) {
        self.init(cornerRadius: radius, style: .continuous)
    }
}
