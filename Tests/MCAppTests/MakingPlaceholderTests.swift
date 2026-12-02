import Foundation
import Testing

@testable import MCApp

/// The placeholder's seconds-left arithmetic (W2, D62): live step rate once a step has finished, the estimate
/// counted down before that, nothing when neither exists; and the caption's rounding and two-second transition.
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

    @Test func aFixedStepCountsDownFromTheFinishItsSamplePredicted() {
        // Step 2 of 8 arrived 10 s into the image and predicted 30 s left. One second later one second remains
        // less; the old arithmetic treated the sample as if it had just arrived and climbed to 33 s.
        #expect(MakingPlaceholder.secondsLeft(step: 2, total: 8, elapsed: 11, estimate: nil, stepElapsed: 10) == 29)
    }

    @Test func aStepSampleAfterNowIsTreatedAsJustArrived() {
        #expect(MakingPlaceholder.secondsLeft(step: 2, total: 8, elapsed: 5, estimate: nil, stepElapsed: 10) == 15)
    }

    @Test func theLiveRateWinsOverTheEstimate() {
        // Steps say 15 s left although the estimate would say more.
        #expect(MakingPlaceholder.secondsLeft(step: 2, total: 8, elapsed: 5, estimate: 60) == 15)
    }

    @Test func theCaptionChangesAtTheTwoSecondLine() {
        let inside = MakingPlaceholder.caption(for: 1.9)
        #expect(inside != nil)
        #expect(inside == MakingPlaceholder.caption(for: 2.0))
        #expect(inside != MakingPlaceholder.caption(for: 2.1))
    }

    @Test func theCaptionRoundsUpToTheNextSecond() {
        let rounded = MakingPlaceholder.caption(for: 12.2)
        #expect(rounded != nil)
        #expect(rounded == MakingPlaceholder.caption(for: 12.9))
        #expect(rounded != MakingPlaceholder.caption(for: 12.0))
    }

    @Test func captionIsNilWhenNothingIsKnown() {
        #expect(MakingPlaceholder.caption(for: nil) == nil)
    }

    @Test func theRingFollowsTheEstimateBeforeTheStepsMove() {
        // 5 s into a 20 s estimate at step 0 of 4: a quarter full, where step/total would still read zero.
        #expect(MakingPlaceholder.ringProgress(step: 0, total: 4, elapsed: 5, estimate: 20) == 0.25)
    }

    @Test func theRingNeverTrailsTheSteps() {
        // The estimate says a tenth, the steps already say half.
        #expect(MakingPlaceholder.ringProgress(step: 2, total: 4, elapsed: 2, estimate: 20) == 0.5)
    }

    @Test func theRingCapsAt95UntilTheImageLands() {
        #expect(MakingPlaceholder.ringProgress(step: 0, total: 4, elapsed: 30, estimate: 20) == 0.95)
    }

    @Test func theRingFallsBackToStepsWithoutAnEstimate() {
        #expect(MakingPlaceholder.ringProgress(step: 1, total: 4, elapsed: 5, estimate: nil) == 0.25)
    }

    @Test func theRingIsIndeterminateBeforeTheFirstStepWithoutAnEstimate() {
        #expect(MakingPlaceholder.ringProgress(step: 0, total: 4, elapsed: 5, estimate: nil) == nil)
        #expect(MakingPlaceholder.ringProgress(step: 0, total: 0, elapsed: 0, estimate: nil) == nil)
    }
}
