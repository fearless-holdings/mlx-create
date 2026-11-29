import SwiftUI

/// The placeholder an image-in-the-making leaves where it will land (W2, D62): the card fill with a slow diagonal
/// shimmer, and while the job runs a progress ring with a time-left caption. Waiting tiles shimmer without a ring.
/// The gallery's pending tile and the conversation strip share it, so a render in progress reads the same everywhere.
struct MakingPlaceholder: View {
    /// What the tile knows about the job. `secondsLeft` is already computed by the caller (``secondsLeft(step:total:elapsed:estimate:)``),
    /// so the view stays pure and re-tickers only re-read it.
    enum State: Equatable, Sendable {
        case waiting
        case running(step: Int, total: Int, secondsLeft: Double?)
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
                if case .running(let step, let total, let left) = state {
                    runningOverlay(step: step, total: total, secondsLeft: left, in: geo.size)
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

    private func runningOverlay(step: Int, total: Int, secondsLeft: Double?, in size: CGSize) -> some View {
        let diameter = min(max(min(size.width, size.height) * 0.28, 28), 40)
        return VStack(spacing: MCSpacing.compact) {
            ring(step: step, total: total)
                .frame(width: diameter, height: diameter)
            if size.height >= 90, let caption = Self.caption(for: secondsLeft) {
                Text(caption)
                    .font(.mcMetadata)
                    .foregroundStyle(.primary)
            }
        }
    }

    /// The ring, accent on an accent-tinted track, trimmed to step/total: truthful and monotone in the steps.
    private func ring(step: Int, total: Int) -> some View {
        let progress = total > 0 ? min(max(Double(step) / Double(total), 0), 1) : 0
        return ZStack {
            Circle()
                .stroke(MCTone.selection.opacity(0.3), lineWidth: 3)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(MCTone.selection, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: progress)
        }
    }

    /// "Almost done" in the last two seconds, then nothing once the time runs out; a plain count otherwise.
    static func caption(for secondsLeft: Double?) -> String? {
        guard let secondsLeft else { return nil }
        if secondsLeft <= 2 { return "Almost done" }
        return "About \(Int(ceil(secondsLeft))) s left"
    }

    /// Seconds left for one image: extrapolated from the live step rate once a step has finished, else counted down
    /// from the estimate, else unknown. Pure, so the ticker and the tests read the same number (W2).
    static func secondsLeft(step: Int, total: Int, elapsed: Double, estimate: Double?) -> Double? {
        if step >= 1, total > 0 {
            return max(0, elapsed * Double(total - step) / Double(step))
        }
        if let estimate {
            return max(0, estimate - elapsed)
        }
        return nil
    }
}
