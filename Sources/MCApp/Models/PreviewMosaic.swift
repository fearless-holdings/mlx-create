import AppKit
import MCCatalog
import SwiftUI

/// A row of catalog preview pictures (D66), up to six tiles at 96 pt, each at its own aspect. With more pictures
/// than tiles one tile crossfades to the next picture about every five seconds; Reduce Motion keeps the row static.
/// The mosaic is cache-only and all or nothing: fewer than four cached pictures and it takes no space at all.
struct PreviewMosaic: View {
    let model: AppModel

    private static let tileHeight: CGFloat = 96
    private static let tileCount = 6

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Resolved cached pictures by their index in `previews`.
    @State private var images: [Int: (preview: PreviewImage, image: NSImage)] = [:]
    /// Which catalog-picture index each tile position currently shows.
    @State private var slots: [Int] = []
    @State private var rotation = PreviewMosaicSelection.Rotation()

    /// The eligible distinct preview descriptors in catalog order. The adult-content preference applies before a
    /// shelf preview ever reaches the cache lookup, and keying the task to this value replaces a mounted mosaic
    /// when the signed catalog changes.
    private var previews: [PreviewImage] {
        PreviewMosaicSelection.deduplicated(model.browser.catalogPreviews(includeNSFW: model.civitai.includeNSFW))
    }

    var body: some View {
        HStack(spacing: MCSpacing.compact) {
            ForEach(Array(slots.enumerated()), id: \.offset) { slot, imageIndex in
                if let item = images[imageIndex] {
                    Image(nsImage: item.image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: width(for: item.preview), height: Self.tileHeight)
                        .clipShape(RoundedRectangle(cornerRadius: MCRadius.field, style: .continuous))
                        // Identity follows the picture, so a slot swap replaces the view and the transition crossfades.
                        .id(imageIndex)
                        .transition(.opacity)
                }
            }
        }
        .task(id: previews) {
            await load(previews)
            // Bytes can arrive while the signed descriptors stay unchanged — the Models sheet fills the shared
            // cache behind this view. The store's cache notification is therefore part of the load key's lifetime:
            // it wakes this same task without making Chat fetch anything itself.
            for await notification in NotificationCenter.default.notifications(
                named: PreviewImageStore.didCacheImageNotification)
            {
                guard !Task.isCancelled else { return }
                guard let sha256 = notification.userInfo?["sha256"] as? String,
                    previews.contains(where: { $0.sha256 == sha256 })
                else { continue }
                await load(previews)
            }
        }
        .task { await rotate() }
    }

    private func width(for preview: PreviewImage) -> CGFloat {
        guard preview.height > 0 else { return Self.tileHeight }
        let ratio = CGFloat(preview.width) / CGFloat(preview.height)
        return Self.tileHeight * min(max(ratio, 1 / 2.5), 2.5)
    }

    /// Loads only bytes already in the preview cache. The initial pass stops after the visible slots plus the next
    /// rotation candidate; later rotations resolve their own cache hits, so a cold empty Chat performs no requests.
    private func load(_ previews: [PreviewImage]) async {
        images = [:]
        slots = []
        rotation = PreviewMosaicSelection.Rotation()
        guard let store = model.previewStore else { return }
        var resolved: [Int: (preview: PreviewImage, image: NSImage)] = [:]
        var initialSlots: [Int] = []
        for (index, preview) in previews.enumerated() {
            guard let item = resolve(preview, store: store) else { continue }
            resolved[index] = item
            if initialSlots.count < Self.tileCount {
                initialSlots.append(index)
            }
            if initialSlots.count == Self.tileCount, resolved.count > Self.tileCount { break }
        }
        guard !Task.isCancelled else { return }
        // All or nothing (D66): fewer than four cached pictures and the mosaic never appears.
        guard initialSlots.count >= 4 else { return }
        images = resolved
        slots = initialSlots
    }

    private func resolve(
        _ preview: PreviewImage, store: PreviewImageStore
    ) -> (preview: PreviewImage, image: NSImage)? {
        guard let file = store.cachedImage(for: preview), let image = NSImage(contentsOf: file) else { return nil }
        return (preview, image)
    }

    /// Every five seconds the next tile in turn crossfades to the next picture in round-robin order. Nothing rotates
    /// when the pictures fit the row or the user asked for less motion.
    private func rotate() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, !reduceMotion else { continue }
            guard previews.count > Self.tileCount, slots.count == Self.tileCount, let store = model.previewStore else { continue }
            guard let next = rotation.next(slots: slots, imageCount: previews.count) else { continue }
            if images[next.image] == nil {
                images[next.image] = resolve(previews[next.image], store: store)
            }
            guard images[next.image] != nil else { continue }
            withAnimation(.easeInOut(duration: 0.6)) {
                slots[next.slot] = next.image
            }
        }
    }
}

/// The mosaic's picture selection and rotation (D66). Pure so the dedupe and cycling are testable.
enum PreviewMosaicSelection {
    /// One copy of each picture: two catalog entries can share one image — the seeded dev catalog does — and the
    /// mosaic must not show it twice.
    static func deduplicated(_ previews: [PreviewImage]) -> [PreviewImage] {
        var seen: Set<String> = []
        return previews.filter { seen.insert($0.sha256).inserted }
    }

    /// Independent round-robin cursors for the slot to change and the picture to show. Skipping currently visible
    /// pictures lets the walk continue after every picture has appeared instead of stopping at the end.
    struct Rotation: Equatable, Sendable {
        var slotCursor = 0
        var imageCursor = 0

        mutating func next(slots: [Int], imageCount: Int) -> (slot: Int, image: Int)? {
            guard imageCount > slots.count, !slots.isEmpty else { return nil }
            for _ in 0..<imageCount {
                let image = imageCursor % imageCount
                imageCursor += 1
                guard !slots.contains(image) else { continue }
                let slot = slotCursor % slots.count
                slotCursor += 1
                return (slot, image)
            }
            return nil
        }
    }
}
