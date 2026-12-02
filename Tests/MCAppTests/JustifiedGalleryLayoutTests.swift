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

    @Test func verticalNeighborChoosesAnotherSelectableCellInTheAdjacentRow() {
        let output = model(width: 500, height: 100, spacing: 8).layout(runs: [
            .init(items: items(Array(repeating: 1, count: 20)), headerHeight: nil)
        ])
        let nearest = output.verticalNeighbor(run: 0, item: 0, below: true)
        let row = output.rows.first { row in row.items.contains(nearest?.item ?? -1) }
        let farthestItem = row?.items.max { left, right in
            guard let row else { return false }
            let lf = row.frames[row.items.firstIndex(of: left)!].midX
            let rf = row.frames[row.items.firstIndex(of: right)!].midX
            let origin = output.frame(run: 0, item: 0)!.midX
            return abs(lf - origin) < abs(rf - origin)
        }

        let target = output.verticalNeighbor(run: 0, item: 0, below: true) { run, item in
            run == 0 && item == farthestItem
        }
        #expect(target?.item == farthestItem)
        #expect(target?.item != nearest?.item)
    }

    @Test func verticalNeighborKeepsTheOriginCentreAcrossAWholeUnavailableRow() {
        let output = model(width: 500, height: 100, spacing: 8).layout(runs: [
            .init(items: items(Array(repeating: 1, count: 20)), headerHeight: nil)
        ])
        let nearest = output.verticalNeighbor(run: 0, item: 0, below: true)
        let blockedRow = output.rows.firstIndex { row in row.items.contains(nearest?.item ?? -1) }
        let blockedItems = blockedRow.map { output.rows[$0].items } ?? []

        let target = output.verticalNeighbor(run: 0, item: 0, below: true) { _, item in
            !blockedItems.contains(item)
        }
        let targetRow = output.rows.firstIndex { row in row.items.contains(target?.item ?? -1) }
        #expect(target != nil)
        #expect(targetRow ?? 0 > (blockedRow ?? 0))
    }

    @Test func tenThousandItemsLayOutFast() {
        var many: [JustifiedGalleryLayoutModel.Item] = []
        for index in 0..<10_000 {
            many.append(JustifiedGalleryLayoutModel.Item(aspect: index.isMultiple(of: 2) ? 1.7 : 0.6))
        }
        let layout = model(width: 1200)
        let started = SuspendingClock.now
        let output = layout.layout(runs: [.init(items: many, headerHeight: nil)])
        let elapsed = SuspendingClock.now - started
        #expect(!output.rows.isEmpty)
        #expect(elapsed < .milliseconds(250))
    }

    @Test func anOverflowingItemMovesWhenTheBreakIsBetterWithoutIt() {
        // Seven squares at 180 pt in a 1000 pt width: the sixth overflows mid-run by 120 pt, so keeping it
        // shrinks the row to 160 and breaking without it stretches the five to 193.6 — closer to the target.
        let output = model().layout(runs: [.init(items: items([1, 1, 1, 1, 1, 1, 1]), headerHeight: nil)])
        #expect(output.rows.count == 2)
        #expect(output.rows[0].frames.count == 5)
        #expect(output.rows[0].height > 180)
        #expect(output.rows[1].frames.count == 2)
    }

    @Test func aSlightlyOverflowingItemStillJoinsTheRow() {
        // Six items at aspect 0.9: the sixth overflows by a hair, and the shrunk row sits closer to the target
        // than a five-item row stretched above it, so the break keeps it.
        let output = model().layout(runs: [.init(items: items([0.9, 0.9, 0.9, 0.9, 0.9, 0.9]), headerHeight: nil)])
        #expect(output.rows[0].frames.count == 6)
        // Gaps count toward the fit: six 162 pt spans leave only 28 pt for five 8 pt gaps, so the row must shrink
        // rather than letting its right edge clip 12 pt past the width.
        #expect((output.rows[0].frames.last?.maxX ?? .infinity) <= 1000.5)
    }

    @Test func theFirstRunPaysNoRunSpacing() {
        // The day header's own spacing is enough; a first run's header starts at the section's top.
        let output = model().layout(runs: [.init(items: items([1, 1]), headerHeight: 22)])
        #expect(output.headers[0]?.minY == 0)
    }

    @Test func laterRunsPayTheRunSpacing() {
        let first = JustifiedGalleryLayoutModel.Run(items: items([1]), headerHeight: nil)
        let second = JustifiedGalleryLayoutModel.Run(items: items([1]), headerHeight: 22)
        let output = model().layout(runs: [first, second])
        #expect((output.headers[1]?.minY ?? 0) > output.rows[0].frames[0].maxY)
    }

    @Test func theContentHeightCoversTheLastRow() {
        let output = model().layout(runs: [.init(items: items([1, 1]), headerHeight: nil)])
        let bottom = output.rows.last!.frames.map(\.maxY).max()!
        #expect(abs(output.contentHeight - bottom) < 0.01)
    }
}
