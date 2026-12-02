import AppKit

/// The gallery's custom layout (W3, D64): an `NSCollectionViewLayout` wrapping ``JustifiedGalleryLayoutModel``.
/// The coordinator feeds it the structure — per day section the runs with their aspects and whether a run carries
/// a group header — and it caches every frame in `prepare()`, so rect queries binary-search instead of laying out.
final class JustifiedGalleryLayout: NSCollectionViewLayout {
    static let dayHeaderKind = "GalleryDayHeader"
    static let groupHeaderKind = "GalleryGroupHeader"
    /// The row target heights (D64): the Canvas column is narrow, the full window is not.
    static let panelTargetHeight: CGFloat = 110
    static let fullWindowTargetHeight: CGFloat = 180
    static let dayHeaderHeight: CGFloat = 30
    static let groupHeaderHeight: CGFloat = 20
    static let inset: CGFloat = MCSpacing.group
    static let spacing: CGFloat = MCSpacing.regular

    struct RunInput: Equatable {
        var aspects: [CGFloat]
        var groupHeader: Bool
    }

    struct SectionInput: Equatable {
        var runs: [RunInput]
    }

    /// The structure to lay out, in section order. Written only on a data change, never per frame.
    private(set) var input: [SectionInput] = []
    var targetHeight: CGFloat = JustifiedGalleryLayout.panelTargetHeight {
        didSet {
            if targetHeight != oldValue { invalidateLayout() }
        }
    }
    private var width: CGFloat = 0

    private var itemAttributes: [IndexPath: NSCollectionViewLayoutAttributes] = [:]
    private var supplementary: [IndexPath: NSCollectionViewLayoutAttributes] = [:]
    /// Every laid-out frame in y order — items and headers together — so rect queries binary-search.
    private var bands: [(rect: CGRect, attributes: NSCollectionViewLayoutAttributes)] = []
    /// The item rows in order across all sections, for the arrow keys.
    private var rows: [(yMid: CGFloat, entries: [(indexPath: IndexPath, frame: CGRect)])] = []
    private var contentHeight: CGFloat = 0

    func setInput(_ input: [SectionInput]) {
        guard input != self.input else { return }
        self.input = input
        invalidateLayout()
    }

    /// The clip width the next pass lays out for. A write invalidates, so it happens only on a real change.
    func fit(width: CGFloat) {
        guard width > 0, width != self.width else { return }
        self.width = width
        invalidateLayout()
    }

    override func prepare() {
        guard width > 0 else { return }
        let inner = max(1, width - 2 * Self.inset)
        var items: [IndexPath: NSCollectionViewLayoutAttributes] = [:]
        var supplementaries: [IndexPath: NSCollectionViewLayoutAttributes] = [:]
        var bands: [(rect: CGRect, attributes: NSCollectionViewLayoutAttributes)] = []
        var rows: [(yMid: CGFloat, entries: [(indexPath: IndexPath, frame: CGRect)])] = []
        var y = Self.inset

        for (section, sectionInput) in input.enumerated() {
            // The day header caps the previous section and opens this one.
            let dayPath = IndexPath(item: 0, section: section)
            let dayAttributes = NSCollectionViewLayoutAttributes(
                forSupplementaryViewOfKind: Self.dayHeaderKind, with: dayPath)
            dayAttributes.frame = CGRect(x: Self.inset, y: y, width: inner, height: Self.dayHeaderHeight)
            supplementaries[dayPath + Self.dayHeaderKind] = dayAttributes
            bands.append((dayAttributes.frame, dayAttributes))
            y += Self.dayHeaderHeight + Self.spacing

            let model = JustifiedGalleryLayoutModel(
                width: inner, targetHeight: targetHeight, spacing: Self.spacing,
                headerHeight: Self.groupHeaderHeight)
            let runs = sectionInput.runs.map {
                JustifiedGalleryLayoutModel.Run(
                    items: $0.aspects.map { JustifiedGalleryLayoutModel.Item(aspect: $0) },
                    headerHeight: $0.groupHeader ? Self.groupHeaderHeight : nil)
            }
            let output = model.layout(runs: runs)

            // Per run: item indexes inside the run map to the section's flat item numbering in run order.
            var runStart: [Int] = []
            var count = 0
            for run in sectionInput.runs {
                runStart.append(count)
                count += run.aspects.count
            }

            for (runIndex, _) in sectionInput.runs.enumerated() {
                if let header = output.headers[runIndex] {
                    let path = IndexPath(item: runIndex, section: section)
                    let attributes = NSCollectionViewLayoutAttributes(
                        forSupplementaryViewOfKind: Self.groupHeaderKind, with: path)
                    attributes.frame = header.offsetBy(dx: Self.inset, dy: y)
                    supplementaries[path + Self.groupHeaderKind] = attributes
                    bands.append((attributes.frame, attributes))
                }
            }
            for row in output.rows {
                var entries: [(indexPath: IndexPath, frame: CGRect)] = []
                for (position, frame) in row.frames.enumerated() {
                    let path = IndexPath(item: runStart[row.run] + row.items[position], section: section)
                    let attributes = NSCollectionViewLayoutAttributes(forItemWith: path)
                    let offsetFrame = frame.offsetBy(dx: Self.inset, dy: y)
                    attributes.frame = offsetFrame
                    items[path] = attributes
                    entries.append((path, offsetFrame))
                    bands.append((offsetFrame, attributes))
                }
                if let first = entries.first {
                    rows.append((first.frame.midY, entries))
                }
            }
            y += output.contentHeight + Self.spacing
        }

        itemAttributes = items
        supplementary = supplementaries
        self.bands = bands.sorted { $0.rect.minY < $1.rect.minY }
        self.rows = rows
        contentHeight = y + Self.inset
    }

    override var collectionViewContentSize: NSSize {
        NSSize(width: width, height: max(contentHeight, 1))
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        // Binary search the y-sorted bands for the first one that could intersect, then scan while they do.
        var low = 0
        var high = bands.count
        while low < high {
            let mid = (low + high) / 2
            if bands[mid].rect.maxY < rect.minY {
                low = mid + 1
            } else {
                high = mid
            }
        }
        var result: [NSCollectionViewLayoutAttributes] = []
        var index = low
        while index < bands.count, bands[index].rect.minY < rect.maxY {
            let band = bands[index]
            if band.rect.intersects(rect) {
                result.append(band.attributes)
            }
            index += 1
        }
        return result
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        itemAttributes[indexPath]
    }

    override func layoutAttributesForSupplementaryView(
        ofKind elementKind: String, at indexPath: IndexPath
    ) -> NSCollectionViewLayoutAttributes? {
        supplementary[indexPath + elementKind]
    }

    /// The nearest selectable item by the origin's horizontal centre in the row above or below, across section and
    /// group boundaries (D64). A row whose nearest cell is not selectable still offers its other selectable cells;
    /// when the whole row is unavailable the search keeps the original centre and crosses to the next row.
    func verticalTarget(
        from indexPath: IndexPath, below: Bool, isSelectable: (IndexPath) -> Bool = { _ in true }
    ) -> IndexPath? {
        guard let rowIndex = rows.firstIndex(where: { $0.entries.contains(where: { $0.indexPath == indexPath }) })
        else { return nil }
        let row = rows[rowIndex]
        guard let entry = row.entries.first(where: { $0.indexPath == indexPath }) else { return nil }
        let midX = entry.frame.midX
        var candidate = below ? rowIndex + 1 : rowIndex - 1
        while rows.indices.contains(candidate) {
            if let target = rows[candidate].entries.filter({ isSelectable($0.indexPath) })
                .min(by: { abs($0.frame.midX - midX) < abs($1.frame.midX - midX) })?.indexPath
            {
                return target
            }
            candidate += below ? 1 : -1
        }
        return nil
    }
}

private func + (left: IndexPath, right: String) -> IndexPath {
    // Supplementary attributes are keyed by index path and kind together; the kind folds into the item bits of a
    // synthetic path so one dictionary serves both kinds. Day headers keep item 0; group headers use the run index
    // offset high enough never to collide with an item or the other kind.
    if right == JustifiedGalleryLayout.groupHeaderKind {
        return IndexPath(item: left.item + 1_000_000, section: left.section)
    }
    return left
}
