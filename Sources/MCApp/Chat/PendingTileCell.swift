import SwiftUI

/// The placeholder tile a queued or running chat job leaves in the gallery (R6, KTD10, W2): `MakingPlaceholder`
/// at the job's aspect. It is never selectable and answers no click. A 1 s ticker re-reads the time-left count
/// inside the cell, so counting down never drives model updates.
struct PendingTileCell: View {
    let tile: PendingTile

    var body: some View {
        GeometryReader { geo in
            TimelineView(.periodic(from: .now, by: 1)) { context in
                MakingPlaceholder(
                    aspectRatio: aspect,
                    state: state(at: context.date)
                )
                .frame(
                    width: Self.aspectFit(aspectRatio: aspect, in: geo.size).width,
                    height: Self.aspectFit(aspectRatio: aspect, in: geo.size).height
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label(at: context.date))
                .accessibilityAddTraits(.isImage)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
        }
    }

    /// The largest rectangle of the render's aspect inside the square grid frame. Finished thumbnails are square
    /// crops in this grid, but the placeholder already reads as the image that will land (W2, D62).
    static func aspectFit(aspectRatio: CGFloat, in size: CGSize) -> CGSize {
        guard aspectRatio > 0, size.width > 0, size.height > 0 else { return size }
        let width = min(size.width, size.height * aspectRatio)
        return CGSize(width: width, height: width / aspectRatio)
    }

    private var aspect: CGFloat {
        guard tile.width > 0, tile.height > 0 else { return 1 }
        return CGFloat(tile.width) / CGFloat(tile.height)
    }

    private func secondsLeft(at date: Date) -> Double? {
        guard tile.isRunning else { return nil }
        let elapsed = tile.startedAt.map { max(0, date.timeIntervalSince($0)) } ?? 0
        return MakingPlaceholder.secondsLeft(
            step: tile.step ?? 0, total: tile.total ?? 0, elapsed: elapsed, estimate: tile.estimatedSeconds,
            stepElapsed: stepElapsed(at: date))
    }

    private func state(at date: Date) -> MakingPlaceholder.State {
        guard tile.isRunning else { return .waiting }
        let elapsed = tile.startedAt.map { max(0, date.timeIntervalSince($0)) } ?? 0
        return .running(
            step: tile.step ?? 0, total: max(tile.total ?? 1, 1), elapsed: elapsed, estimate: tile.estimatedSeconds,
            stepElapsed: stepElapsed(at: date))
    }

    private func stepElapsed(at date: Date) -> Double? {
        guard let startedAt = tile.startedAt, let observedAt = tile.stepObservedAt else { return nil }
        return min(max(0, observedAt.timeIntervalSince(startedAt)), max(0, date.timeIntervalSince(startedAt)))
    }

    /// "Image being made, step 3 of 8, about 12 seconds left" while the step is known; plainer when it is not or
    /// the tile only waits.
    private func label(at date: Date) -> String {
        var base: String
        if let step = tile.step, let total = tile.total, total > 0, tile.isRunning {
            base = "Image being made, step \(step) of \(total)"
        } else {
            base = tile.isRunning ? "Image being made" : "Image waiting to be made"
        }
        if let left = secondsLeft(at: date) {
            base += ", about \(Int(ceil(left))) seconds left"
        }
        return base
    }
}
