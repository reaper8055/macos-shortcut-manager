import XCTest
@testable import ShortcutManager

final class ImportReviewStateTests: XCTestCase {
    private func summary(guarded: [UUID], skipped: [String] = []) -> ImportSummary {
        ImportSummary(sourceName: "Test", appliedCount: 3, disabledByGuardIDs: guarded, skippedMessages: skipped)
    }

    func testPendingIDsRequireUnreviewedAndExistingHotkeys() {
        let a = UUID(), b = UUID(), c = UUID()
        var state = ImportReviewState()
        state.summary = summary(guarded: [a, b, c])
        state.record([a, b])
        // c never recorded; b no longer exists
        XCTAssertEqual(state.pendingReviewIDs { $0 != b }, [a])
        XCTAssertTrue(ImportReviewState().pendingReviewIDs { _ in true }.isEmpty)
    }

    func testClearSummaryOnlyWhenNothingPendingAndNothingSkipped() {
        let a = UUID()
        var state = ImportReviewState()
        state.summary = summary(guarded: [a])
        state.record([a])

        state.clearSummaryIfResolved { _ in true }
        XCTAssertNotNil(state.summary, "pending review keeps the summary")

        XCTAssertTrue(state.markReviewed(a))
        state.clearSummaryIfResolved { _ in true }
        XCTAssertNil(state.summary)

        var withSkips = ImportReviewState()
        withSkips.summary = summary(guarded: [a], skipped: ["skipped one"])
        withSkips.clearSummaryIfResolved { _ in true }
        XCTAssertNotNil(withSkips.summary, "skipped messages keep the summary")

        var skippedOnly = ImportReviewState()
        skippedOnly.summary = summary(guarded: [], skipped: ["skipped one"])
        skippedOnly.clearSummaryIfResolved { _ in true }
        XCTAssertNotNil(skippedOnly.summary)
    }

    func testMarkReviewedForgetAndPrune() {
        let a = UUID(), b = UUID()
        var state = ImportReviewState()
        state.record([a, b])
        XCTAssertFalse(state.markReviewed(UUID()))
        XCTAssertTrue(state.markReviewed(a))
        XCTAssertFalse(state.markReviewed(a))
        state.record([a])
        state.forget(a)
        XCTAssertEqual(state.unreviewedIDs, [b])
        state.prune(existingIDs: [])
        XCTAssertTrue(state.unreviewedIDs.isEmpty)
    }
}
