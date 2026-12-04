import AppKit
import MCLibrary
import SwiftUI

/// The gallery grid (HLD §6, §10): an `NSCollectionView` inside an `NSScrollView`, because SwiftUI lazy grids struggle
/// at 10k+ thumbnails. Items host the SwiftUI `ImageCell`. The model stays the single source of truth; this bridge
/// only keeps a diffable snapshot of the image ids and reconfigures the items whose selection state changed.
/// The paging decision (D64), pure so the tests can drive it: the flattened item index across every section
/// triggers the next page when it comes within the paging distance of the end. Section offsets, not
/// `indexPath.item`, because rows span day sections.
enum GalleryPaging {
    /// The item's index in newest-first order across all sections, and the total item count.
    static func globalIndex(indexPath: IndexPath, sectionItemCounts: [Int]) -> (global: Int, total: Int) {
        var global = indexPath.item
        var total = 0
        for (section, count) in sectionItemCounts.enumerated() {
            if section < indexPath.section { global += count }
            total += count
        }
        return (global, total)
    }

    static let distance = 12

    static func shouldLoadMore(global: Int, total: Int, hasMore: Bool, distance: Int = distance) -> Bool {
        hasMore && total > 0 && global >= total - distance
    }
}

struct GalleryCollection: NSViewRepresentable {
    let model: AppModel
    /// Passed by value so SwiftUI re-runs `updateNSView` when the gallery or the selection changes.
    let images: [LibraryImage]
    let selection: Set<UUID>
    let fullWindow: Bool
    /// Placeholder tiles before the images; only Chat mode passes any (KTD10).
    let pending: [PendingTile]
    /// Scrollable room under the last row — the folded chat container's height (R3).
    let bottomInset: CGFloat
    /// Bumped when the calendar day rolls over, so the structure re-derives and "Today" never goes stale in a
    /// window left open past midnight.
    let dayEpoch: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeNSView(context: Context) -> NSScrollView {
        context.coordinator.makeScrollView()
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        // Read so a day rollover re-runs this update and the structure's titles re-derive.
        _ = dayEpoch
        context.coordinator.update(
            images: images, selection: selection, fullWindow: fullWindow, pending: pending,
            bottomInset: bottomInset, dayEpoch: dayEpoch)
    }

    @MainActor
    final class Coordinator: NSObject, NSCollectionViewDelegate {
        /// The diffable section key: the section's day at start-of-day in the local calendar (W3, D64).
        typealias Section = Date

        /// Loads the next page when an item this close to the end is about to display.

        let model: AppModel
        private weak var scrollView: NSScrollView?
        weak var collectionView: NSCollectionView?
        var dataSource: NSCollectionViewDiffableDataSource<Section, UUID>?
        /// Lookup for the item provider, which receives only an id. Rebuilt from the model on every update.
        private var imagesByID: [UUID: LibraryImage] = [:]
        /// The placeholder tiles by their derived id, rebuilt on every update; Chat mode only (KTD10).
        var pendingByID: [UUID: PendingTile] = [:]
        /// The selection the items were last configured with, so changes reconfigure only the affected items.
        private var appliedSelection: Set<UUID> = []
        private var isFullWindow = false
        /// The scroll-to-top requests already served (D63); each ``AppModel/requestGalleryScrollToTop()`` bumps the counter.
        private var lastScrollToTopRequest = 0
        /// Section index to its day, and each day's header title, rebuilt on every update (W3).
        private var sectionDays: [Date] = []
        private var dayTitles: [Date: String] = [:]
        /// Group headers by section index and run index inside the section.
        private var groupHeaders: [Int: [Int: GalleryStructure.GroupHeader]] = [:]
        /// The structural input and derived structure behind the layout. Progress, selection and inset updates leave
        /// this key unchanged, so they never re-bucket the loaded gallery on the main thread (W3, D64).
        private var structureKey: StructureKey?
        private var cachedStructure: GalleryStructure?
        /// The structure's flattened ids by section and in item order, reused verbatim while the key is unchanged.
        private var cachedIDsBySection: [(day: Date, ids: [UUID])] = []
        private var cachedIDs: [UUID] = []
        /// Section start offsets and total count behind the paging threshold, maintained with the applied structure.
        private var pagingOffsets: [Int] = []
        private var pagingTotal = 0

        /// Gallery mode opens with the grid focused, so Return and the arrow keys work before the first click. The view may not
        /// be in a window yet when the mode is restored at launch, so the focus move waits for the next run-loop turn.
        private func focusGridOnceInWindow() {
            DispatchQueue.main.async { [weak self] in
                guard let collectionView = self?.collectionView else { return }
                collectionView.window?.makeFirstResponder(collectionView)
            }
        }

        init(model: AppModel) {
            self.model = model
            // A remount (closing the large view rebuilds the grid) must not re-serve requests a previous
            // coordinator already served: seeding from the model's counter leaves only genuinely new bumps.
            lastScrollToTopRequest = model.galleryScrollToTopRequest
        }

        func makeScrollView() -> NSScrollView {
            let layout = JustifiedGalleryLayout()

            let collectionView = GalleryCollectionView(frame: .zero)
            collectionView.collectionViewLayout = layout
            collectionView.register(GalleryCollectionItem.self, forItemWithIdentifier: GalleryCollectionItem.identifier)
            collectionView.register(PendingCollectionItem.self, forItemWithIdentifier: PendingCollectionItem.identifier)
            for kind in [JustifiedGalleryLayout.dayHeaderKind, JustifiedGalleryLayout.groupHeaderKind] {
                collectionView.register(
                    GalleryHeaderView.self, forSupplementaryViewOfKind: kind,
                    withIdentifier: NSUserInterfaceItemIdentifier(kind))
            }
            collectionView.isSelectable = false
            collectionView.backgroundColors = [.clear]
            collectionView.autoresizingMask = [.width, .height]
            collectionView.delegate = self

            let scrollView = NSScrollView()
            scrollView.documentView = collectionView
            scrollView.hasVerticalScroller = true
            scrollView.autohidesScrollers = true
            scrollView.drawsBackground = false
            scrollView.borderType = .noBorder
            // The bottom inset comes from the chat container's height; nothing else adjusts it.
            scrollView.automaticallyAdjustsContentInsets = false

            self.scrollView = scrollView
            self.collectionView = collectionView
            // The tile frames the large view's entrance zooms from (W6), in the chat content's named space.
            // AppKit answers bottom-left window coordinates; the y flip measures from the window's top, and the
            // content origin the Chat mode reports moves the rect into the overlay's space.
            model.galleryTileFrame = { [weak collectionView, weak self] id in
                guard let collectionView, let self, let indexPath = self.dataSource?.indexPath(for: id),
                    let item = collectionView.item(at: indexPath), let window = collectionView.window
                else { return nil }
                let raw = item.view.convert(item.view.bounds, to: nil)
                let height = window.contentView?.frame.height ?? 0
                let windowRect = CGRect(x: raw.minX, y: height - raw.maxY, width: raw.width, height: raw.height)
                return ChatZoomGeometry.convertToContentSpace(windowRect, contentOrigin: self.model.chatZStackOrigin)
            }
            collectionView.onDelete = { [model = self.model] in Task { await model.deleteSelected() } }
            collectionView.onSelectAll = { [model = self.model] in model.selectAllGalleryImages() }
            collectionView.onMove = { [weak self] direction in self?.moveSelection(direction) }
            collectionView.onOpen = { [model = self.model] in
                guard let id = model.galleryArrowOrigin else { return }
                if model.windowMode == .chat {
                    // Return in Chat mode opens the highlighted tile large; in Gallery mode it opens in Canvas.
                    model.selectGalleryImage(id, click: .plain)
                    model.chat.openLarge(id, rect: model.galleryTileFrame?(id))
                } else {
                    model.openInCanvas(id)
                }
            }
            let source = NSCollectionViewDiffableDataSource<Section, UUID>(collectionView: collectionView) {
                [weak self] collectionView, indexPath, id in
                self?.makeItem(collectionView, indexPath: indexPath, id: id)
            }
            source.supplementaryViewProvider = {
                [weak self] (grid: NSCollectionView, kind: String, path: IndexPath) -> (NSView & NSCollectionViewElement)? in
                self?.makeHeader(grid, kind: kind, indexPath: path)
            }
            dataSource = source
            return scrollView
        }

        /// The ids whose items are reconfigured in place: kept ids whose image record or pending tile changed — a
        /// running tile's step keeps its id, so a progress-only update shows only here — plus the items whose
        /// selection state flipped, so a click touches just the tiles it changed. New and removed ids are handled by
        /// the item list itself.
        static func changedItemIDs(
            images newImages: [UUID: LibraryImage], was oldImages: [UUID: LibraryImage],
            pending newPending: [UUID: PendingTile], was oldPending: [UUID: PendingTile],
            selection: Set<UUID>, appliedSelection: Set<UUID>
        ) -> Set<UUID> {
            var changed = Set<UUID>()
            for (id, image) in newImages {
                if let old = oldImages[id], old != image { changed.insert(id) }
            }
            for (id, tile) in newPending {
                if let old = oldPending[id], old != tile { changed.insert(id) }
            }
            if selection != appliedSelection {
                changed.formUnion(selection.symmetricDifference(appliedSelection))
            }
            return changed
        }

        /// Brings the grid in line with the model. A changed id list goes to the data source as items only — never
        /// `reloadItems`, which recreates items and flickers the grid on every progress tick. Kept ids whose image
        /// record, tile or selection state changed are reconfigured in place on their visible items; off-screen
        /// items pick the new lookups up when they scroll in.
        func update(
            images: [LibraryImage], selection: Set<UUID>, fullWindow: Bool, pending: [PendingTile],
            bottomInset: CGFloat, dayEpoch: Int
        ) {
            guard let dataSource else { return }
            scrollView?.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: bottomInset, right: 0)
            if fullWindow != isFullWindow {
                isFullWindow = fullWindow
                if fullWindow { focusGridOnceInWindow() }
            }
            // Pending tiles lead Today; an edition's grouping may put them in their job's run (W3, D64, D69).
            var newPendingByID: [UUID: PendingTile] = [:]
            newPendingByID.reserveCapacity(pending.count)
            for tile in pending where newPendingByID[tile.id] == nil {
                newPendingByID[tile.id] = tile
            }
            var jobs: [UUID: GalleryJobInfo] = [:]
            for tile in pending where jobs[tile.jobID] == nil {
                if let job = model.queueJobs.first(where: { $0.id == tile.jobID }) {
                    jobs[tile.jobID] = GalleryJobInfo(prompt: job.promptSnippet, plannedImages: job.batchCount)
                }
            }
            let key = StructureKey(
                images: images,
                pending: pending.map { PendingStructureKey(id: $0.id, jobID: $0.jobID, width: $0.width, height: $0.height) },
                jobs: jobs.map { JobStructureKey(id: $0.key, prompt: $0.value.prompt, plannedImages: $0.value.plannedImages) }
                    .sorted { $0.id.uuidString < $1.id.uuidString },
                dayEpoch: dayEpoch)
            var headerContentChanged = false
            let structureChanged = key != structureKey || cachedStructure == nil
            let structure: GalleryStructure
            let idsBySection: [(day: Date, ids: [UUID])]
            let ids: [UUID]
            var newByID = imagesByID
            if structureChanged {
                structure = GalleryStructure.derive(
                    images: images, pending: pending, jobs: jobs, now: Date(), calendar: .current,
                    grouping: model.extensions.generation.galleryGrouping)
                newByID = [:]
                newByID.reserveCapacity(images.count)
                for image in images where newByID[image.id] == nil {
                    newByID[image.id] = image
                }

                var days: [Date] = []
                var titles: [Date: String] = [:]
                var groups: [Int: [Int: GalleryStructure.GroupHeader]] = [:]
                var sectionInputs: [JustifiedGalleryLayout.SectionInput] = []
                var newIDsBySection: [(day: Date, ids: [UUID])] = []
                for (sectionIndex, daySection) in structure.sections.enumerated() {
                    days.append(daySection.day)
                    titles[daySection.day] = daySection.title
                    var runs: [JustifiedGalleryLayout.RunInput] = []
                    var runIDs: [UUID] = []
                    for (runIndex, run) in daySection.runs.enumerated() {
                        if let header = run.header {
                            groups[sectionIndex, default: [:]][runIndex] = header
                        }
                        runs.append(
                            JustifiedGalleryLayout.RunInput(
                                aspects: run.items.map(\.aspect), groupHeader: run.header != nil))
                        runIDs += run.items.map(\.id)
                    }
                    sectionInputs.append(JustifiedGalleryLayout.SectionInput(runs: runs))
                    newIDsBySection.append((daySection.day, runIDs))
                }
                headerContentChanged = dayTitles != titles || groupHeaders != groups
                sectionDays = days
                dayTitles = titles
                groupHeaders = groups
                idsBySection = newIDsBySection
                ids = newIDsBySection.flatMap(\.ids)
                cachedIDsBySection = newIDsBySection
                cachedIDs = ids
                var offsets: [Int] = []
                var total = 0
                for section in newIDsBySection {
                    offsets.append(total)
                    total += section.ids.count
                }
                pagingOffsets = offsets
                pagingTotal = total
                if let layout = collectionView?.collectionViewLayout as? JustifiedGalleryLayout {
                    layout.setInput(sectionInputs)
                }
                structureKey = key
                cachedStructure = structure
            } else {
                structure = cachedStructure!
                idsBySection = cachedIDsBySection
                ids = cachedIDs
            }
            if let layout = collectionView?.collectionViewLayout as? JustifiedGalleryLayout {
                layout.targetHeight = fullWindow ? JustifiedGalleryLayout.fullWindowTargetHeight : JustifiedGalleryLayout.panelTargetHeight
            }

            // While the key is unchanged its images are the same records in the same order, so comparing those
            // lookup tables again is structural work in disguise. Live pending progress and selection still compare.
            let changed = Self.changedItemIDs(
                images: structureChanged ? newByID : [:], was: structureChanged ? imagesByID : [:],
                pending: newPendingByID, was: pendingByID,
                selection: selection, appliedSelection: appliedSelection)

            let shownSnapshot = dataSource.snapshot()
            let shownIDs = shownSnapshot.itemIdentifiers
            let shownShape = shownSnapshot.sectionIdentifiers.map { ($0, shownSnapshot.itemIdentifiers(inSection: $0)) }
            let sameShape =
                shownShape.count == idsBySection.count
                && zip(shownShape, idsBySection).allSatisfy { shown, new in
                    shown.0 == new.day && shown.1 == new.ids
                }
            imagesByID = newByID
            pendingByID = newPendingByID
            appliedSelection = selection

            // W1: only images this update inserts — and only images `prependImage` recorded — enter with the
            // scale-and-fade. Anything else in the landed set aged out through a reload, a filter or a switch and
            // must enter plainly, so the whole set is consumed here either way. The consume mutates the model, so
            // it is deferred out of the view update: mutating observable state synchronously here re-invalidates
            // the view and spins the main runloop forever.
            let inserted = Set(ids).subtracting(shownIDs)
            let recorded = model.newlyLandedImageIDs
            let landed = recorded.intersection(inserted)
            if !recorded.isEmpty {
                DispatchQueue.main.async {
                    self.model.newlyLandedImageIDs.subtract(recorded)
                }
            }

            let headersChanged = structureChanged && headerContentChanged
            let revealToTop = model.galleryScrollToTopRequest != lastScrollToTopRequest
            if revealToTop { lastScrollToTopRequest = model.galleryScrollToTopRequest }

            if headersChanged, sameShape {
                var refresh = dataSource.snapshot()
                refresh.reloadSections(refresh.sectionIdentifiers)
                dataSource.apply(refresh, animatingDifferences: false)
            }

            guard !sameShape || !changed.isEmpty || !landed.isEmpty else {
                if revealToTop { scrollToTop() }
                return
            }

            if !sameShape {
                var snapshot = NSDiffableDataSourceSnapshot<Section, UUID>()
                snapshot.appendSections(idsBySection.map(\.day))
                for section in idsBySection {
                    snapshot.appendItems(section.ids, toSection: section.day)
                }
                applyKeepingScroll(snapshot, dataSource: dataSource, restoresScroll: !revealToTop) { [weak self] in
                    self?.reconfigureVisible(changed, dataSource: dataSource)
                    self?.animateLanded(landed, dataSource: dataSource)
                    if revealToTop { self?.scrollToTop() }
                }
            } else {
                reconfigureVisible(changed, dataSource: dataSource)
                animateLanded(landed, dataSource: dataSource)
                if revealToTop { scrollToTop() }
            }
        }

        /// A requested scroll back to the top (``AppModel/requestGalleryScrollToTop()``, D63, D69):
        /// animated, unless Reduce Motion is on. Snapshot-driven reveals call this only after the data source has
        /// completed; restoring the pre-insert anchor first would otherwise undo the jump.
        private func scrollToTop() {
            guard let scrollView else { return }
            let clip = scrollView.contentView
            let target = NSPoint(x: clip.bounds.minX, y: 0)
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                clip.scroll(to: target)
                scrollView.reflectScrolledClipView(clip)
            } else {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.3
                    clip.animator().setBoundsOrigin(target)
                }
            }
        }

        /// The one-time entrance of images that just landed (W1): a short scale-and-fade spring, or a plain fade
        /// under Reduce Motion. Items not visible yet are left alone; they scroll in already settled.
        private func animateLanded(_ ids: Set<UUID>, dataSource: NSCollectionViewDiffableDataSource<Section, UUID>) {
            guard !ids.isEmpty, let collectionView else { return }
            collectionView.layoutSubtreeIfNeeded()
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            for id in ids {
                guard let indexPath = dataSource.indexPath(for: id), let item = collectionView.item(at: indexPath)
                else { continue }
                let view = item.view
                view.wantsLayer = true
                guard let layer = view.layer else { continue }

                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                fade.duration = reduceMotion ? 0.2 : 0.35
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.opacity = 1
                layer.add(fade, forKey: "mc-landed-fade")

                guard !reduceMotion else { continue }
                let spring = CASpringAnimation(keyPath: "transform")
                // A backing layer's anchor sits at (0, 0), so a plain scale grows the tile from its corner;
                // translate the layer's centre to the origin, scale, and translate back instead.
                let centre = CGPoint(x: layer.bounds.midX, y: layer.bounds.midY)
                var shrink = CATransform3DTranslate(CATransform3DIdentity, centre.x, centre.y, 0)
                shrink = CATransform3DScale(shrink, 0.92, 0.92, 1)
                shrink = CATransform3DTranslate(shrink, -centre.x, -centre.y, 0)
                spring.fromValue = NSValue(caTransform3D: shrink)
                spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
                spring.mass = 1
                spring.stiffness = 220
                spring.damping = 24
                spring.duration = 0.35
                layer.transform = CATransform3DIdentity
                layer.add(spring, forKey: "mc-landed-scale")
            }
        }

        /// The day or group header for a supplementary index path: the day titles key on the section, the group
        /// headers on the run index the layout stamped into the path's item.
        private func makeHeader(
            _ collectionView: NSCollectionView, kind: String, indexPath: IndexPath
        ) -> (NSView & NSCollectionViewElement)? {
            let identifier = NSUserInterfaceItemIdentifier(kind)
            guard
                let view = collectionView.makeSupplementaryView(
                    ofKind: kind, withIdentifier: identifier, for: indexPath) as? GalleryHeaderView
            else { return nil }
            if kind == JustifiedGalleryLayout.dayHeaderKind {
                guard sectionDays.indices.contains(indexPath.section),
                    let title = dayTitles[sectionDays[indexPath.section]]
                else { return view }
                view.configure(day: title)
            } else {
                guard let header = groupHeaders[indexPath.section]?[indexPath.item] else { return view }
                view.configure(group: header)
            }
            return view
        }

        private func makeItem(_ collectionView: NSCollectionView, indexPath: IndexPath, id: UUID) -> NSCollectionViewItem? {
            guard pendingByID[id] != nil || imagesByID[id] != nil else { return nil }
            let identifier =
                pendingByID[id] != nil ? PendingCollectionItem.identifier : GalleryCollectionItem.identifier
            let item = collectionView.makeItem(withIdentifier: identifier, for: indexPath)
            configure(item, id: id)
            return item
        }

        /// Fills `item` — dequeued by `makeItem` or already on screen — with `id`'s current content. Reused items swap
        /// their hosting view's root view in place, keeping SwiftUI state such as a cell's hover.
        private func configure(_ item: NSCollectionViewItem, id: UUID) {
            if let tile = pendingByID[id] {
                (item as? PendingCollectionItem)?.configure(PendingTileCell(tile: tile))
                return
            }
            guard let image = imagesByID[id], let galleryItem = item as? GalleryCollectionItem else { return }
            galleryItem.configure(
                ImageCell(
                    model: model,
                    image: image,
                    thumbnailURL: model.thumbnailURL(for: image),
                    isSelected: appliedSelection.contains(id),
                    onSelect: { [weak self] in self?.select(id) },
                    onReusePrompt: { [model = self.model] in model.reusePrompt(of: image) },
                    onReuseSettings: { [model = self.model] in model.reuseSettings(of: image) }),
                onRightClick: { [model = self.model] in model.prepareGalleryMenu(for: id) })
        }

        /// Reconfigures the visible items for `ids` without touching the data source, so a progress tick does not
        /// recreate them. An id with no visible item needs nothing: the provider reads the current lookups when it
        /// scrolls in. Call after an apply's completion so `indexPath(for:)` reflects the new snapshot.
        private func reconfigureVisible(_ ids: Set<UUID>, dataSource: NSCollectionViewDiffableDataSource<Section, UUID>) {
            guard let collectionView else { return }
            for id in ids {
                guard let indexPath = dataSource.indexPath(for: id), let item = collectionView.item(at: indexPath)
                else { continue }
                configure(item, id: id)
            }
        }

        /// Applies without visible animation and then restores the scroll position. The data source does not keep the
        /// visible content in place when rows are inserted above it, so a prepended image would push the view down. The
        /// anchor is the top visible item and its offset from the top of the clip view, and it is captured only when
        /// scrolled down: at the top, the newest image should stay in view.
        ///
        /// `animatingDifferences: false` reloads the whole collection view on AppKit, which rebuilds every cell and
        /// restarts each thumbnail's `AsyncImage`, so the grid blinks when an image lands. Once items are on screen the
        /// snapshot is applied as a diff inside a zero-duration animation group instead: only the inserted and removed
        /// items change, without motion. The first fill still reloads, as it has nothing to keep.
        private func applyKeepingScroll(
            _ snapshot: NSDiffableDataSourceSnapshot<Section, UUID>,
            dataSource: NSCollectionViewDiffableDataSource<Section, UUID>,
            restoresScroll: Bool = true,
            then completion: (() -> Void)? = nil
        ) {
            let anchor = restoresScroll ? scrollAnchor(dataSource: dataSource) : nil
            let finish: () -> Void = { [weak self] in
                if restoresScroll { self?.restoreScroll(to: anchor, dataSource: dataSource) }
                completion?()
            }
            guard dataSource.snapshot().numberOfItems > 0 else {
                dataSource.apply(snapshot, animatingDifferences: false, completion: finish)
                return
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                context.allowsImplicitAnimation = false
                dataSource.apply(snapshot, animatingDifferences: true, completion: finish)
            }
        }

        private func scrollAnchor(
            dataSource: NSCollectionViewDiffableDataSource<Section, UUID>
        ) -> (id: UUID, offset: CGFloat)? {
            guard let scrollView, let collectionView, let layout = collectionView.collectionViewLayout else { return nil }
            let clip = scrollView.contentView
            guard clip.bounds.minY > 0,
                let first = collectionView.indexPathsForVisibleItems().min(),
                let id = dataSource.itemIdentifier(for: first),
                let attributes = layout.layoutAttributesForItem(at: first)
            else { return nil }
            return (id, attributes.frame.minY - clip.bounds.minY)
        }

        private func restoreScroll(
            to anchor: (id: UUID, offset: CGFloat)?,
            dataSource: NSCollectionViewDiffableDataSource<Section, UUID>
        ) {
            guard let anchor, let scrollView, let collectionView, let layout = collectionView.collectionViewLayout,
                let indexPath = dataSource.indexPath(for: anchor.id)
            else { return }
            collectionView.layoutSubtreeIfNeeded()
            guard let attributes = layout.layoutAttributesForItem(at: indexPath) else { return }
            let clip = scrollView.contentView
            let target = NSRect(
                origin: NSPoint(x: clip.bounds.minX, y: attributes.frame.minY - anchor.offset),
                size: clip.bounds.size
            )
            clip.scroll(to: clip.constrainBoundsRect(target).origin)
            scrollView.reflectScrolledClipView(clip)
        }

        func collectionView(
            _ collectionView: NSCollectionView,
            willDisplay item: NSCollectionViewItem,
            forRepresentedObjectAt indexPath: IndexPath
        ) {
            guard model.hasMoreImages, pagingOffsets.indices.contains(indexPath.section) else { return }
            let global = pagingOffsets[indexPath.section] + indexPath.item
            guard GalleryPaging.shouldLoadMore(global: global, total: pagingTotal, hasMore: true)
            else { return }
            // The model ignores a trigger while a page is already loading, so repeated calls here are harmless.
            Task { await model.loadMoreImages() }
        }
    }
}
