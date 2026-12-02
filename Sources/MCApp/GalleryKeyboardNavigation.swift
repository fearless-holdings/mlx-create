import AppKit
import MCLibrary

/// Tile click and keyboard navigation for the gallery collection (R1, R4, W3, D64).
extension GalleryCollection.Coordinator {
    /// A click on a tile: ⌘ toggles, ⇧ selects the range, and a plain click selects only that tile (R1). The grid then
    /// takes keyboard focus.
    func select(_ id: UUID) {
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        let click: GalleryClick = flags.contains(.command) ? .toggle : flags.contains(.shift) ? .range : .plain
        if click == .range {
            let ordered = dataSource?.snapshot().itemIdentifiers.filter { pendingByID[$0] == nil } ?? []
            model.selectGalleryImage(id, click: click, orderedIDs: ordered)
        } else {
            model.selectGalleryImage(id, click: click)
        }
        // A plain click in Chat mode opens the tile large (R4); ⌘ and ⇧ keep their selection behaviour.
        if click == .plain, model.windowMode == .chat {
            model.chat.openLarge(id, rect: model.galleryTileFrame?(id))
        }
        collectionView?.window?.makeFirstResponder(collectionView)
    }

    /// An arrow key (W3, D64): left and right step the newest-first order across sections; up and down move to
    /// the nearest image by horizontal centre in the row across, which the layout resolves. Pending tiles answer
    /// no selection, so a vertical move skips past them. The ends clamp; nothing wraps.
    func moveSelection(_ direction: GalleryMoveDirection) {
        guard let dataSource, let layout = collectionView?.collectionViewLayout as? JustifiedGalleryLayout else { return }
        let ids = dataSource.snapshot().itemIdentifiers.filter { pendingByID[$0] == nil }
        var target: UUID?
        switch direction {
        case .previous:
            target = GalleryNavigation.move(from: model.galleryArrowOrigin, in: ids, by: -1)
        case .next:
            target = GalleryNavigation.move(from: model.galleryArrowOrigin, in: ids, by: 1)
        case .up, .down:
            guard let origin = model.galleryArrowOrigin ?? ids.first else { return }
            guard let path = dataSource.indexPath(for: origin) else {
                // A new generation can leave `selection` pointing at a job or another non-image value. An absent
                // origin means no origin, so ↑↓ still select the first image instead of going dead.
                target = ids.first
                break
            }
            if model.galleryArrowOrigin == nil {
                target = origin
                break
            }
            if let candidate = layout.verticalTarget(
                from: path, below: direction == .down,
                isSelectable: {
                    dataSource.itemIdentifier(for: $0).map { pendingByID[$0] == nil } ?? false
                })
            {
                target = dataSource.itemIdentifier(for: candidate)
            }
        }
        guard let target else { return }
        model.selectGalleryImage(target, click: .plain)
        if let indexPath = dataSource.indexPath(for: target) {
            collectionView?.scrollToItems(at: [indexPath], scrollPosition: .nearestVerticalEdge)
        }
    }

}
