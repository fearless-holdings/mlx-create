import CoreGraphics
import Foundation

/// The justified grid's geometry engine (W3, D64): pure, so the layout object and the tests read the same frames.
/// Rows fill the available width exactly, except each run's last row, which keeps the target height and aligns left.
struct JustifiedGalleryLayoutModel: Sendable {
    /// One laid-out item: its aspect ratio (width / height), clamped to the 1:2.5–2.5:1 band.
    struct Item: Equatable, Sendable {
        var aspect: CGFloat
    }

    /// A run of items laid out together: the images of one group, or a day's ungrouped flow. A run always starts on
    /// a new row, carries an optional header above it, and its last row is never stretched (D64).
    struct Run: Equatable, Sendable {
        var items: [Item]
        /// The header's height when the run has one; nil for the headerless flow.
        var headerHeight: CGFloat?
    }

    /// One row's output: the frames of its items in order, in the layout's coordinate space.
    struct RowLayout: Equatable, Sendable {
        /// The run and the item indexes inside it, parallel to `frames`.
        var run: Int
        var items: [Int]
        var frames: [CGRect]
        /// The row's height after stretching; the target height on an unstretched last row.
        var height: CGFloat
    }

    struct Output: Equatable, Sendable {
        /// Per run, in order: the header frame when the run has one.
        var headers: [Int: CGRect]
        var rows: [RowLayout]
        var contentHeight: CGFloat
    }

    var width: CGFloat
    var targetHeight: CGFloat
    var spacing: CGFloat
    /// The gap between a header and its first row, and between runs.
    var runSpacing: CGFloat
    /// A header's height, applied when a run asks for one.
    var headerHeight: CGFloat

    static let maxAspect: CGFloat = 2.5

    init(width: CGFloat, targetHeight: CGFloat, spacing: CGFloat, runSpacing: CGFloat? = nil, headerHeight: CGFloat = 22) {
        self.width = width
        self.targetHeight = targetHeight
        self.spacing = spacing
        self.runSpacing = runSpacing ?? spacing
        self.headerHeight = headerHeight
    }

    static func clampedAspect(_ aspect: CGFloat) -> CGFloat {
        min(max(aspect, 1 / maxAspect), maxAspect)
    }

    /// Lays the runs out top to bottom. Greedy rows: items join at the target height until the row reaches the
    /// width, then the row scales so it fills the width exactly; a run's leftover row keeps the target height.
    func layout(runs: [Run]) -> Output {
        var headers: [Int: CGRect] = [:]
        var rows: [RowLayout] = []
        var y: CGFloat = 0
        for (runIndex, run) in runs.enumerated() {
            if runIndex > 0 {
                y += runSpacing
            }
            if run.headerHeight != nil {
                headers[runIndex] = CGRect(x: 0, y: y, width: width, height: headerHeight)
                y += headerHeight + spacing
            }
            var rowItems: [Int] = []
            var rowWidths: [CGFloat] = []
            var rowWidth: CGFloat = 0
            var index = 0
            while index < run.items.count {
                let aspect = Self.clampedAspect(run.items[index].aspect)
                let itemWidth = targetHeight * aspect
                let added = rowItems.isEmpty ? itemWidth : itemWidth + spacing
                rowItems.append(index)
                rowWidths.append(itemWidth)
                rowWidth += added
                index += 1
                // The row closes once it fills the width, or at the run's end. At an overflow mid-run the break
                // goes where the row height lands closer to the target: closing with the item shrinks the row
                // below it, closing without stretches it above; the excluded item opens the next row. A row
                // always holds at least one item.
                var close = rowWidth >= width || index == run.items.count
                if rowWidth >= width, rowItems.count > 1, index < run.items.count {
                    let count = rowItems.count
                    let spansWith = rowWidth - spacing * CGFloat(count - 1)
                    let heightWith = targetHeight * (width - spacing * CGFloat(count - 1)) / spansWith
                    let spansWithout = spansWith - (rowWidths.last ?? 0)
                    let heightWithout = targetHeight * (width - spacing * CGFloat(count - 2)) / spansWithout
                    if abs(heightWithout - targetHeight) < abs(heightWith - targetHeight) {
                        rowItems.removeLast()
                        rowWidths.removeLast()
                        rowWidth -= added
                        index -= 1
                    }
                    close = true
                }
                if close {
                    let isLastRow = index == run.items.count
                    let spans = rowWidth - spacing * CGFloat(rowItems.count - 1)
                    // A run's last row is never stretched up (D64); it only shrinks when even the target height
                    // would overflow, which a single wide item can do.
                    let inner = width - spacing * CGFloat(rowItems.count - 1)
                    let fitsAtTarget = rowWidth <= width
                    let height = isLastRow && fitsAtTarget ? targetHeight : targetHeight * inner / spans
                    var x: CGFloat = 0
                    var frames: [CGRect] = []
                    frames.reserveCapacity(rowItems.count)
                    for itemIndex in rowItems {
                        let itemAspect = Self.clampedAspect(run.items[itemIndex].aspect)
                        let itemWidth = height * itemAspect
                        frames.append(CGRect(x: x, y: y, width: itemWidth, height: height))
                        x += itemWidth + spacing
                    }
                    rows.append(RowLayout(run: runIndex, items: rowItems, frames: frames, height: height))
                    y += height + spacing
                    rowItems = []
                    rowWidths = []
                    rowWidth = 0
                }
            }
        }
        // Trailing spacing under the last row is the layout's bottom margin, not extra content.
        let height = rows.isEmpty ? 0 : y - spacing
        return Output(headers: headers, rows: rows, contentHeight: max(0, height))
    }
}

extension JustifiedGalleryLayoutModel.Output {
    /// The frame of one item, addressed by its run and index inside the run; nil for an unknown pair.
    func frame(run: Int, item: Int) -> CGRect? {
        for row in rows where row.run == run {
            if let position = row.items.firstIndex(of: item) {
                return row.frames[position]
            }
        }
        return nil
    }

    /// The nearest selectable item in the row above or below by the origin's horizontal centre (D64's ↑↓), crossing
    /// run boundaries. A row whose nearest cell is unavailable still offers its other selectable cells; when the whole
    /// row is unavailable the search keeps the origin's centre and crosses to the next row. Nil when none exists.
    func verticalNeighbor(
        run: Int, item: Int, below: Bool, isSelectable: (Int, Int) -> Bool = { _, _ in true }
    ) -> (run: Int, item: Int)? {
        guard let rowIndex = rows.firstIndex(where: { $0.run == run && $0.items.contains(item) }),
            let frame = frame(run: run, item: item)
        else { return nil }
        let midX = frame.midX
        var candidate = below ? rowIndex + 1 : rowIndex - 1
        while rows.indices.contains(candidate) {
            let row = rows[candidate]
            let selectable = row.frames.enumerated().filter { isSelectable(row.run, row.items[$0.offset]) }
            if let best = selectable.min(by: { abs($0.element.midX - midX) < abs($1.element.midX - midX) }) {
                return (row.run, row.items[best.offset])
            }
            candidate += below ? 1 : -1
        }
        return nil
    }
}
