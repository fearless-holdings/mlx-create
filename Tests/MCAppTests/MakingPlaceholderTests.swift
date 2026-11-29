import Foundation
import Testing

@testable import MCApp

/// The placeholder's seconds-left arithmetic (W2, D62): live step rate once a step has finished, the estimate
/// counted down before that, nothing when neither exists; and the caption wording at the "almost done" line.
@Suite struct MakingPlaceholderTests {
    @Test func stepRateExtrapolatesOnceAStepFinished() {
        // 10 s elapsed at step 2 of 8: 6 more steps at 5 s each.
        #expect(MakingPlaceholder.secondsLeft(step: 2, total: 8, elapsed: 10, estimate: 30) == 30)
    }

    @Test func theLastStepLeavesNoTime() {
        #expect(MakingPlaceholder.secondsLeft(step: 8, total: 8, elapsed: 40, estimate: nil) == 0)
    }

    @Test func beforeTheFirstStepTheEstimateCountsDown() {
        #expect(MakingPlaceholder.secondsLeft(step: 0, total: 8, elapsed: 4, estimate: 30) == 26)
    }

    @Test func aSpentEstimateFloorsAtZero() {
        #expect(MakingPlaceholder.secondsLeft(step: 0, total: 8, elapsed: 40, estimate: 30) == 0)
    }

    @Test func withoutStepsOrAnEstimateNothingIsKnown() {
        #expect(MakingPlaceholder.secondsLeft(step: 0, total: 0, elapsed: 4, estimate: nil) == nil)
    }

    @Test func theLiveRateWinsOverTheEstimate() {
        // Steps say 15 s left although the estimate would say more.
        #expect(MakingPlaceholder.secondsLeft(step: 2, total: 8, elapsed: 5, estimate: 60) == 15)
    }

    @Test func captionReadsAlmostDoneInsideTwoSeconds() {
        #expect(MakingPlaceholder.caption(for: 1.9) == "Almost done")
        #expect(MakingPlaceholder.caption(for: 2.0) == "Almost done")
    }

    @Test func captionCountsUpToTheNextSecond() {
        #expect(MakingPlaceholder.caption(for: 12.2) == "About 13 s left")
        #expect(MakingPlaceholder.caption(for: 12.0) == "About 12 s left")
    }

    @Test func captionIsNilWhenNothingIsKnown() {
        #expect(MakingPlaceholder.caption(for: nil) == nil)
    }
}
