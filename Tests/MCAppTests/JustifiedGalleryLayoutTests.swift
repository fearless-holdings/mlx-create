import CoreGraphics
import Foundation
import Testing

@testable import MCApp

/// The justified grid's rows (W3, D64): rows fill the width, a run's last row keeps the target height, extreme
/// ratios clamp, a run starts on a new row with its header above it, and ↑↓ answer the nearest item by midX.
@Suite struct JustifiedGalleryLayoutTests {
    private func model(width: CGFloat = 1000, height: CGFloat = 180, spacing: CGFloat = 8) -> JustifiedGalleryLayoutModel {
        JustifiedGalleryLayoutModel(width: width, targetHeight: height, spacing: spacing)
    }

    private func items(_ aspects: [CGFloat]) -> [JustifiedGalleryLayoutModel.Item] {
        aspects.map { JustifiedGalleryLayoutModel.Item(aspect: $0) }
    }

    @Test func aRowFillsTheWidthExactly() {
        // Six squares at 180 pt overshoot 1000 at target height, so the row scales down to fill the width exactly.
        let output = model().layout(runs: [.init(items: items([1, 1, 1, 1, 1, 1]), headerHeight: nil)])
        let row = output.rows[0]
        #expect(row.frames.count == 6)
        let right = row.frames.last!.maxX
        #expect(abs(right - 1000) < 0.5)
        #expect(row.height != 180)
    }

    @Test func aRunsLastRowKeepsTheTargetHeight() {
        // Four wide items: three fill the first row, the last row holds one item and stays at target.
        let output = model().layout(runs: [.init(items: items([2, 2, 2, 2]), headerHeight: nil)])
        #expect(output.rows.count == 2)
        #expect(output.rows[1].height == 180)
        #expect(output.rows[1].frames.count == 1)
        #expect(output.rows[1].frames[0].minX == 0)
    }

    @Test func ratiosClampToTheBand() {
        #expect(JustifiedGalleryLayoutModel.clampedAspect(4) == 2.5)
        #expect(JustifiedGalleryLayoutModel.clampedAspect(0.1) == 0.4)
        #expect(JustifiedGalleryLayoutModel.clampedAspect(1) == 1)
    }

    @Test func aRunStartsOnANewRow() {
        // Two runs of one wide item each: the second never joins the first's row.
        let run = JustifiedGalleryLayoutModel.Run(items: items([2]), headerHeight: nil)
        let output = model().layout(runs: [run, run])
        #expect(output.rows.count == 2)
        #expect(output.rows[0].run == 0)
        #expect(output.rows[1].run == 1)
    }

    @Test func aHeaderSitsAboveItsRun() {
        let output = model().layout(runs: [.init(items: items([1, 1]), headerHeight: 22)])
        let header = output.headers[0]
        #expect(header != nil)
        #expect(header!.maxY <= output.rows[0].frames[0].minY)
        #expect(header!.height == 22)
    }

    @Test func aHeaderlessRunHasNoHeader() {
        let output = model().layout(runs: [.init(items: items([1]), headerHeight: nil)])
        #expect(output.headers.isEmpty)
    }

    @Test func verticalNeighborFindsTheNearestMidX() {
        // Two rows of squares; the item below the first square is the row-two item nearest its centre.
        let output = model(width: 400, height: 100, spacing: 8).layout(runs: [
            .init(items: items([1, 1, 1, 1, 1, 1, 1, 1]), headerHeight: nil)
        ])
        #expect(output.rows.count == 2)
        let below = output.verticalNeighbor(run: 0, item: 0, below: true)
        #expect(below != nil)
        #expect(below?.item == output.rows[1].items.first)
        let above = output.verticalNeighbor(run: 0, item: below!.item, below: false)
        #expect(above?.item == 0)
    }

    @Test func verticalNeighborCrossesRunBoundaries() {
        let first = JustifiedGalleryLayoutModel.Run(items: items([1]), headerHeight: nil)
        let second = JustifiedGalleryLayoutModel.Run(items: items([1]), headerHeight: 22)
        let output = model().layout(runs: [first, second])
        let below = output.verticalNeighbor(run: 0, item: 0, below: true)
        #expect(below?.run == 1)
    }

    @Test func thereIsNoNeighbourPastTheEnds() {
        let output = model().layout(runs: [.init(items: items([1]), headerHeight: nil)])
        #expect(output.verticalNeighbor(run: 0, item: 0, below: true) == nil)
        #expect(output.verticalNeighbor(run: 0, item: 0, below: false) == nil)
    }

    @Test func tenThousandItemsLayOutFast() {
        var many: [JustifiedGalleryLayoutModel.Item] = []
        for index in 0..<10_000 {
            many.append(JustifiedGalleryLayoutModel.Item(aspect: index.isMultiple(of: 2) ? 1.7 : 0.6))
        }
        let layout = model(width: 1200)
        let started = ContinuousClock.now
        let output = layout.layout(runs: [.init(items: many, headerHeight: nil)])
        let elapsed = ContinuousClock.now - started
        #expect(!output.rows.isEmpty)
        #expect(elapsed < .milliseconds(250))
    }

    @Test func theContentHeightCoversTheLastRow() {
        let output = model().layout(runs: [.init(items: items([1, 1]), headerHeight: nil)])
        let bottom = output.rows.last!.frames.map(\.maxY).max()!
        #expect(abs(output.contentHeight - bottom) < 0.01)
    }
}
