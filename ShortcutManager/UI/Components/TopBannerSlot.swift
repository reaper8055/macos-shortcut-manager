import SwiftUI

/// Single top banner slot for the main window.
///
/// Several notices can be active at once (background error, imported-action review, import warnings,
/// logout reminder). Instead of stacking them above the table, the slot shows only the highest-priority
/// one and a `+N more` / `Show less` disclosure button when others are active.
struct TopBannerSlot: View {
    /// Active notices, highest priority first.
    enum Kind: Int, CaseIterable, Comparable {
        case backgroundError
        case pendingReview
        case importWarnings
        case needsLogout

        static func < (lhs: Kind, rhs: Kind) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    @Environment(ShortcutStore.self) private var store
    @Environment(UIState.self) private var ui
    @State private var isExpanded: Bool

    init(initiallyExpanded: Bool = false) {
        _isExpanded = State(initialValue: initiallyExpanded)
    }

    /// The notices that are currently active, ordered by priority (highest first).
    static func activeKinds(in store: ShortcutStore) -> [Kind] {
        var kinds: [Kind] = []
        if store.backgroundError != nil { kinds.append(.backgroundError) }
        if store.lastImportSummary != nil, !store.pendingImportedReviewIDs.isEmpty {
            kinds.append(.pendingReview)
        }
        if !store.lastImportWarnings.isEmpty { kinds.append(.importWarnings) }
        if store.needsLogout { kinds.append(.needsLogout) }
        return kinds
    }

    var body: some View {
        let kinds = Self.activeKinds(in: store)
        let visible = isExpanded ? kinds : Array(kinds.prefix(1))

        VStack(spacing: 0) {
            ForEach(visible, id: \.self) { kind in
                banner(for: kind)
                Divider()
            }
            if kinds.count > 1 {
                disclosureRow(hiddenCount: kinds.count - 1)
                Divider()
            }
        }
        .onChange(of: kinds.count) { _, newCount in
            if newCount <= 1 { isExpanded = false }
        }
    }

    private func disclosureRow(hiddenCount: Int) -> some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            Button {
                isExpanded.toggle()
            } label: {
                Text(isExpanded ? "Show less" : "+\(hiddenCount) more")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("banner.moreToggle")
            .accessibilityHint(
                isExpanded
                    ? "Collapses additional notices"
                    : "Shows \(hiddenCount) additional \(hiddenCount == 1 ? "notice" : "notices")"
            )
        }
    }

    @ViewBuilder
    private func banner(for kind: Kind) -> some View {
        switch kind {
        case .backgroundError:
            if let backgroundError = store.backgroundError {
                StatusBanner(
                    severity: .error,
                    message: backgroundError.message,
                    recovery: backgroundError.recovery,
                    cornerRadius: 0,
                    actionTitle: "Dismiss"
                ) {
                    store.backgroundError = nil
                }
            }
        case .pendingReview:
            let pendingReviewIDs = store.pendingImportedReviewIDs
            if let summary = store.lastImportSummary, let firstID = pendingReviewIDs.first {
                let count = pendingReviewIDs.count
                let appliedWord = summary.appliedCount == 1 ? "shortcut" : "shortcuts"
                let actionWord = count == 1 ? "action" : "actions"
                StatusBanner(
                    severity: .warning,
                    message: "Imported \(summary.appliedCount) \(appliedWord) — \(count) guarded \(actionWord) imported disabled for review.",
                    systemImage: "exclamationmark.shield.fill",
                    cornerRadius: 0,
                    actionTitle: "Review Disabled (\(count))"
                ) {
                    ui.requestNavigate(
                        sidebar: .custom,
                        selecting: ShortcutEntry.id(forCustom: firstID),
                        clearFilters: true
                    )
                }
            }
        case .importWarnings:
            StatusBanner(
                severity: .warning,
                message: Self.importWarningsSummary(store.lastImportWarnings),
                recovery: store.lastImportWarnings.count > 1 ? store.lastImportWarnings.joined(separator: " ") : nil,
                cornerRadius: 0,
                actionTitle: "Dismiss"
            ) {
                store.lastImportWarnings = []
            }
        case .needsLogout:
            StatusBanner(
                severity: .warning,
                message: "Some system shortcut changes may require logging out and back in to take effect.",
                cornerRadius: 0,
                actionTitle: "Dismiss"
            ) {
                store.needsLogout = false
            }
        }
    }

    static func importWarningsSummary(_ warnings: [String]) -> String {
        if warnings.count == 1, let first = warnings.first {
            return first
        }
        return "\(warnings.count) shortcuts were skipped during profile import."
    }
}
