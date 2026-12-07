import Foundation

/// Tracks which imported custom hotkeys were disabled by the script guard and still await user review,
/// together with the post-import summary banner that surfaces them.
struct ImportReviewState: Equatable, Sendable {
    var summary: ImportSummary?
    private(set) var unreviewedIDs: Set<UUID> = []

    /// Guarded imported hotkeys still unreviewed and still present in the store.
    func pendingReviewIDs(isExistingHotkey: (UUID) -> Bool) -> [UUID] {
        guard let summary else { return [] }
        return summary.disabledByGuardIDs.filter { unreviewedIDs.contains($0) && isExistingHotkey($0) }
    }

    /// Drops the summary once nothing in it needs attention any more (no pending reviews, no skipped messages).
    mutating func clearSummaryIfResolved(isExistingHotkey: (UUID) -> Bool) {
        guard let summary,
              !summary.disabledByGuardIDs.isEmpty,
              summary.skippedMessages.isEmpty,
              pendingReviewIDs(isExistingHotkey: isExistingHotkey).isEmpty
        else { return }
        self.summary = nil
    }

    /// Returns false when `id` was not awaiting review.
    mutating func markReviewed(_ id: UUID) -> Bool {
        unreviewedIDs.remove(id) != nil
    }

    mutating func record(_ ids: [UUID]) {
        unreviewedIDs.formUnion(ids)
    }

    mutating func forget(_ id: UUID) {
        unreviewedIDs.remove(id)
    }

    /// Forgets review entries for hotkeys that no longer exist.
    mutating func prune(existingIDs: Set<UUID>) {
        unreviewedIDs.formIntersection(existingIDs)
    }
}
