import AppKit
import SwiftUI

/// The gallery grid's AppKit building blocks (W3): the collection view subclass, the hosted item types and the
/// header view, split from `GalleryCollectionView.swift` under the per-file size budget.

/// The collection view is the document of an `NSScrollView`, which does not size its document to the layout's content.
/// This keeps the frame at the clip width and at least the content height, so the scroll range matches the grid. It
/// takes keyboard focus when a tile is clicked, so Delete and ⌘A act on the gallery while the prompt field keeps typing
/// to itself (D37).
final class GalleryCollectionView: NSCollectionView {
    var onDelete: (() -> Void)?
    var onSelectAll: (() -> Void)?
    /// An arrow key's move in the grid (W3): a direction the layout resolves, not a column count.
    var onMove: ((GalleryMoveDirection) -> Void)?
    var onOpen: (() -> Void)?

    private enum KeyCode {
        static let returnKey: UInt16 = 36
        static let keypadEnter: UInt16 = 76
        static let delete: UInt16 = 51
        static let forwardDelete: UInt16 = 117
        static let left: UInt16 = 123
        static let right: UInt16 = 124
        static let down: UInt16 = 125
        static let up: UInt16 = 126
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        // Delete, the arrow keys and the shortcuts each need no modifier that would mean another command. A shifted arrow
        // is left to the system: it does not mean "select the neighbour", and a ⇧-range must not collapse to one tile.
        let flags = event.modifierFlags
        let plain = flags.intersection([.command, .option, .control]).isEmpty
        if plain {
            switch event.keyCode {
            case KeyCode.returnKey, KeyCode.keypadEnter:
                onOpen?()
                return
            case KeyCode.delete, KeyCode.forwardDelete:
                onDelete?()
                return
            // ← → step the order; ↑ ↓ cross to the nearest row above or below. The ends clamp, so nothing wraps.
            case KeyCode.left where !flags.contains(.shift):
                onMove?(.previous)
                return
            case KeyCode.right where !flags.contains(.shift):
                onMove?(.next)
                return
            case KeyCode.down where !flags.contains(.shift):
                onMove?(.down)
                return
            case KeyCode.up where !flags.contains(.shift):
                onMove?(.up)
                return
            default:
                break
            }
        }
        super.keyDown(with: event)
    }

    override func selectAll(_ sender: Any?) {
        onSelectAll?()
    }

    override func layout() {
        guard let clip = enclosingScrollView?.contentView, let grid = collectionViewLayout as? JustifiedGalleryLayout else {
            super.layout()
            return
        }
        // Fit before the layout pass starts, then read the content height only after `super` has given the layout its
        // pass: `prepare()` is what recomputes that height for the new width. Resizing the document can itself schedule
        // one more pass; the next pass then finds the size already correct and stops.
        grid.fit(width: clip.bounds.width)
        super.layout()
        let content = grid.collectionViewContentSize
        let size = NSSize(width: clip.bounds.width, height: max(content.height, clip.bounds.height))
        if frame.size != size {
            setFrameSize(size)
        }
    }
}

/// The tile's container. A right-click would otherwise land on the hosted SwiftUI view, which would open its context menu
/// before the grid could apply the selection rule (R2). Returning itself from `hitTest` for a right-click lets the tile
/// update the selection first, then hand the click on to the hosted view.
final class GalleryItemView: NSView {
    var onRightClick: (() -> Void)?
    weak var hosted: NSView?

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard hit != nil, let event = NSApp.currentEvent else { return hit }
        let isContextClick =
            event.type == .rightMouseDown
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        return isContextClick ? self : hit
    }

    /// A control-click opens the context menu like a right-click, so it applies the selection rule first.
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?()
        hosted?.rightMouseDown(with: event)
    }
}

/// One gallery tile. It hosts the SwiftUI `ImageCell` and is reused, so `configure` replaces the root view each time.
final class GalleryCollectionItem: NSCollectionViewItem {
    static var identifier: NSUserInterfaceItemIdentifier { NSUserInterfaceItemIdentifier("GalleryItem") }

    private var hostingView: NSHostingView<ImageCell>?
    private var itemView: GalleryItemView? { view as? GalleryItemView }

    override func loadView() {
        view = GalleryItemView()
    }

    func configure(_ cell: ImageCell, onRightClick: @escaping () -> Void) {
        itemView?.onRightClick = onRightClick
        if let hostingView {
            hostingView.rootView = cell
            return
        }
        let hosting = NSHostingView(rootView: cell)
        // The item's frame decides the size; the hosted view must not push its intrinsic size back into the layout.
        hosting.sizingOptions = []
        hosting.frame = view.bounds
        hosting.autoresizingMask = [.width, .height]
        view.addSubview(hosting)
        itemView?.hosted = hosting
        hostingView = hosting
    }
}

/// One placeholder tile (KTD10): it hosts `PendingTileCell`, is never selectable, and answers no click or menu.
final class PendingCollectionItem: NSCollectionViewItem {
    static var identifier: NSUserInterfaceItemIdentifier { NSUserInterfaceItemIdentifier("PendingTileItem") }

    private var hostingView: NSHostingView<PendingTileCell>?

    override func loadView() {
        view = NSView()
    }

    func configure(_ cell: PendingTileCell) {
        if let hostingView {
            hostingView.rootView = cell
            return
        }
        let hosting = NSHostingView(rootView: cell)
        hosting.sizingOptions = []
        hosting.frame = view.bounds
        hosting.autoresizingMask = [.width, .height]
        view.addSubview(hosting)
        hostingView = hosting
    }
}

/// The arrow-key directions the grid resolves (W3, D64): horizontal steps the newest-first order, vertical crosses rows.
enum GalleryMoveDirection {
    case previous, next, up, down
}

/// A day or group header in the grid (W3, D64): SwiftUI-hosted like the cells, never selectable or focusable.
final class GalleryHeaderView: NSView, NSCollectionViewElement {
    private var hosting: NSHostingView<AnyView>?

    func configure(day title: String) {
        configure(
            Text(title)
                .font(.mcRowTitle)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading))
    }

    func configure(group header: GalleryStructure.GroupHeader) {
        configure(
            HStack(spacing: MCSpacing.compact) {
                Text(header.prompt)
                    .font(.mcSupporting)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
                Text("· \(header.count)")
                    .font(.mcSupporting)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .layoutPriority(2)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading))
    }

    private func configure<V: View>(_ view: V) {
        let root = AnyView(view)
        if let hosting {
            hosting.rootView = root
            return
        }
        let hosted = NSHostingView(rootView: root)
        hosted.sizingOptions = []
        hosted.frame = bounds
        hosted.autoresizingMask = [.width, .height]
        addSubview(hosted)
        hosting = hosted
    }
}
