import SwiftUI

/// Shared header for the System / App Menu / Custom detail panes: kind label, title, subtitle and
/// an optional trailing accessory (Delete button, ID badge, ...). Callers supply the outer `20pt` padding.
struct DetailHeader<Trailing: View>: View {
    let kindLabel: String
    let systemImage: String
    let title: String
    let subtitle: String
    let badge: StatusPill.Kind?
    let badgeIdentifier: String?
    @ViewBuilder let trailing: () -> Trailing

    init(
        kindLabel: String,
        systemImage: String,
        title: String,
        subtitle: String,
        badge: StatusPill.Kind? = nil,
        badgeIdentifier: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.kindLabel = kindLabel
        self.systemImage = systemImage
        self.title = title
        self.subtitle = subtitle
        self.badge = badge
        self.badgeIdentifier = badgeIdentifier
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Label(kindLabel, systemImage: systemImage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let badge {
                        badgeView(badge)
                    }
                }
                Text(title)
                    .font(.title2.bold())
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            trailing()
        }
    }

    @ViewBuilder
    private func badgeView(_ kind: StatusPill.Kind) -> some View {
        if let badgeIdentifier {
            StatusPill(kind: kind)
                .accessibilityIdentifier(badgeIdentifier)
        } else {
            StatusPill(kind: kind)
        }
    }
}
