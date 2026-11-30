import AppKit
import MCCatalog
import SwiftUI

/// A row of catalog preview pictures (D66), up to six tiles at 96 pt, each at its own aspect. With more pictures
/// than tiles one tile crossfades to the next picture about every five seconds; Reduce Motion keeps the row static.
/// The mosaic is all or nothing: fewer than four resolved pictures and it takes no space at all.
struct PreviewMosaic: View {
    let model: AppModel

    private static let tileHeight: CGFloat = 96
    private static let tileCount = 6

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The pictures that resolved, in catalog order.
    @State private var images: [(preview: PreviewImage, image: NSImage)] = []
    /// Which picture each tile position currently shows, as indexes into `images`.
    @State private var slots: [Int] = []

    var body: some View {
        HStack(spacing: MCSpacing.compact) {
            ForEach(Array(slots.enumerated()), id: \.offset) { slot, imageIndex in
                if images.indices.contains(imageIndex) {
                    let item = images[imageIndex]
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
        .task { await load() }
        .task { await rotate() }
    }

    private func width(for preview: PreviewImage) -> CGFloat {
        guard preview.height > 0 else { return Self.tileHeight }
        let ratio = CGFloat(preview.width) / CGFloat(preview.height)
        return Self.tileHeight * min(max(ratio, 1 / 2.5), 2.5)
    }

    private func load() async {
        guard images.isEmpty, let store = model.previewStore else { return }
        var resolved: [(preview: PreviewImage, image: NSImage)] = []
        for preview in PreviewMosaicSelection.deduplicated(model.browser.catalogPreviews) {
            guard let file = await store.image(for: preview), let image = NSImage(contentsOf: file) else { continue }
            resolved.append((preview, image))
        }
        guard !Task.isCancelled else { return }
        images = resolved
        // All or nothing (D66): fewer than four resolved pictures and the mosaic never appears.
        if resolved.count >= 4 {
            slots = Array(resolved.prefix(Self.tileCount).indices)
        }
    }

    /// Every five seconds the next tile in turn crossfades to the next unused picture. Nothing rotates when the
    /// pictures fit the row or the user asked for less motion.
    private func rotate() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, !reduceMotion else { continue }
            guard images.count > Self.tileCount, slots.count == Self.tileCount else { continue }
            let slot = slots.indices.min(by: { slots[$0] < slots[$1] }) ?? 0
            let used = Set(slots)
            guard let nextIndex = images.indices.first(where: { !used.contains($0) }) else { continue }
            withAnimation(.easeInOut(duration: 0.6)) {
                slots[slot] = nextIndex
            }
        }
    }
}

/// The mosaic's picture selection (D66). Pure so the dedupe is testable.
enum PreviewMosaicSelection {
    /// One copy of each picture: two catalog entries can share one image — the seeded dev catalog does — and the
    /// mosaic must not show it twice.
    static func deduplicated(_ previews: [PreviewImage]) -> [PreviewImage] {
        var seen: Set<String> = []
        return previews.filter { seen.insert($0.sha256).inserted }
    }
}
