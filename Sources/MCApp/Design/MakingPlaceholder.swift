import SwiftUI

/// The placeholder an image-in-the-making leaves where it will land (W2, D62): the card fill with a slow diagonal
/// shimmer, and while the job runs a progress ring with a time-left caption. Waiting tiles shimmer without a ring.
/// The gallery's pending tile and the conversation strip share it, so a render in progress reads the same everywhere.
struct MakingPlaceholder: View {
    /// What the tile knows about the job. `secondsLeft` is already computed by the caller (``secondsLeft(step:total:elapsed:estimate:)``),
    /// so the view stays pure and re-tickers only re-read it.
    enum State: Equatable, Sendable {
        case waiting
        case running(step: Int, total: Int, elapsed: Double, estimate: Double?, stepElapsed: Double?)
    }

    /// The image-to-be's aspect ratio (width / height), for callers that lay the tile out at the job's aspect.
    /// The placeholder itself fills the frame it is given; the ratio is a label for accessibility and future layout.
    var aspectRatio: CGFloat = 1
    var state: State

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var shimmerPhase: CGFloat = -1

    var body: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: MCRadius.card)
                    .fill(MCTone.cardFill)
                if !reduceMotion {
                    shimmer(in: geo.size)
                }
                if case .running(let step, let total, let elapsed, let estimate, let stepElapsed) = state {
                    runningOverlay(step: step, total: total, elapsed: elapsed, estimate: estimate, stepElapsed: stepElapsed, in: geo.size)
                }
            }
        }
        .clipped()
    }

    // MARK: - Shimmer

    /// A soft neutral band sweeping the tile on a ~2.4 s period: white in dark, black in light, low opacity, masked
    /// to the card. No colour: the placeholder must not read as the image itself.
    private func shimmer(in size: CGSize) -> some View {
        let shine = colorScheme == .dark ? Color.white : Color.black
        let band = LinearGradient(
            colors: [shine.opacity(0), shine.opacity(0.16), shine.opacity(0)],
            startPoint: .leading, endPoint: .trailing)
        let bandWidth = max(size.width, 1) * 0.45
        let travel = size.width + bandWidth * 2
        return Rectangle()
            .fill(band)
            .frame(width: bandWidth)
            .rotationEffect(.degrees(18))
            .scaleEffect(1.6)
            .offset(x: shimmerPhase * travel / 2)
            .mask(RoundedRectangle(cornerRadius: MCRadius.card).fill())
            .onAppear {
                shimmerPhase = -1
                withAnimation(.linear(duration: 2.4).repeatForever(autoreverses: false)) {
                    shimmerPhase = 1
                }
            }
    }

    // MARK: - Running overlay

    private func runningOverlay(step: Int, total: Int, elapsed: Double, estimate: Double?, stepElapsed: Double?, in size: CGSize)
        -> some View
    {
        let diameter = min(max(min(size.width, size.height) * 0.28, 28), 40)
        return VStack(spacing: MCSpacing.compact) {
            ring(step: step, total: total, elapsed: elapsed, estimate: estimate)
                .frame(width: diameter, height: diameter)
            if size.height >= 90,
                let caption = Self.caption(
                    for: Self.secondsLeft(step: step, total: total, elapsed: elapsed, estimate: estimate, stepElapsed: stepElapsed))
            {
                Text(caption)
                    .font(.mcMetadata)
                    .foregroundStyle(.primary)
            }
        }
    }

    /// The time-left ring (D62): a full-accent arc on a neutral track over a backing disc, because Safelight against
    /// the bare card fill measures under 3:1. The value follows the estimate's countdown and never steps backwards;
    /// before the first step without an estimate a 25% arc spins instead. The backing disc stands 2.5 pt proud of
    /// the ring, so the arc always contrasts with what is behind it.
    private func ring(step: Int, total: Int, elapsed: Double, estimate: Double?) -> some View {
        let progress = Self.ringProgress(step: step, total: total, elapsed: elapsed, estimate: estimate)
        return ZStack {
            Circle()
                .fill(MCTone.ringBacking)
            Circle()
                .stroke(.primary.opacity(MCTone.ringTrackOpacity), lineWidth: MCStroke.makingRing)
                .padding(MCSize.makingRingInset)
            if let progress {
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(MCTone.selection, style: StrokeStyle(lineWidth: MCStroke.makingRing, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(MCSize.makingRingInset)
                    // The 1 s tick's increment glides over the tick itself, so the sweep reads continuous.
                    .animation(reduceMotion ? nil : .linear(duration: 1), value: progress)
            } else {
                IndeterminateArc()
                    .padding(MCSize.makingRingInset)
            }
        }
    }

    /// The ring's fill (D62): the estimate's elapsed fraction leads — the steps of a 4–8-step turbo model would sit
    /// at zero for most of the render — with the step fraction as the floor, so the ring never goes backwards.
    /// Capped at 0.95 until the image lands: a full ring means done, not still waiting. Nil when neither input
    /// exists yet, which the caller shows as the indeterminate arc. Pure, so the ticker and the tests agree.
    static func ringProgress(step: Int, total: Int, elapsed: Double, estimate: Double?) -> Double? {
        let stepped = total > 0 ? min(max(Double(step) / Double(total), 0), 1) : 0
        if let estimate, estimate > 0 {
            return max(stepped, min(elapsed / estimate, 0.95))
        }
        if total > 0, step > 0 { return stepped }
        return nil
    }

    /// "Almost done" in the last two seconds, then nothing once the time runs out; a plain count otherwise.
    static func caption(for secondsLeft: Double?) -> String? {
        guard let secondsLeft else { return nil }
        if secondsLeft <= 2 { return "Almost done" }
        return "About \(Int(ceil(secondsLeft))) s left"
    }

    /// Seconds left for one image: extrapolated from the live step rate once a step has finished, else counted down
    /// from the estimate, else unknown. `stepElapsed` is the elapsed time when the latest step sample arrived. The
    /// finish time that sample predicted is fixed until the next sample: subtracting the ticks since then keeps the
    /// visible and spoken countdown moving down instead of stretching as elapsed time grows. Pure, so the ticker and
    /// the tests read the same number (W2).
    static func secondsLeft(step: Int, total: Int, elapsed: Double, estimate: Double?, stepElapsed: Double? = nil) -> Double? {
        if step >= 1, total > 0 {
            guard let stepElapsed else {
                return max(0, elapsed * Double(total - step) / Double(step))
            }
            let sampleElapsed = min(max(stepElapsed, 0), elapsed)
            let remainingAtSample = sampleElapsed * Double(total - step) / Double(step)
            return max(0, remainingAtSample - (elapsed - sampleElapsed))
        }
        if let estimate {
            return max(0, estimate - elapsed)
        }
        return nil
    }
}

/// The ring's indeterminate state (D62): a 25% accent arc spinning once a second. Reduce Motion holds it still —
/// the tile already says the job runs through its shimmer-free tint and the caption.
private struct IndeterminateArc: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turns = 0.0

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.25)
            .stroke(MCTone.selection, style: StrokeStyle(lineWidth: MCStroke.makingRing, lineCap: .round))
            .rotationEffect(.degrees(-90 + turns * 360))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) {
                    turns = 1
                }
            }
    }
}
