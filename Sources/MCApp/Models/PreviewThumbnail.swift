import AppKit
import MCCatalog
import SwiftUI

/// A catalog entry's preview picture (D66), loaded through the shared cache. The slot exists only for entries that
/// carry a `preview_image`; anything that does not resolve shows nothing, because a preview is decoration.
struct PreviewThumbnail: View {
    let preview: PreviewImage
    let store: PreviewImageStore?
    var height: CGFloat = 64

    @State private var image: NSImage?

    private var width: CGFloat {
        guard preview.height > 0 else { return height }
        let ratio = CGFloat(preview.width) / CGFloat(preview.height)
        // Clamped like the gallery, so an extreme aspect cannot squeeze a row sideways.
        return height * min(max(ratio, 1 / 2.5), 2.5)
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: width, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: MCRadius.field, style: .continuous))
            } else {
                // Holds the row's shape while the bytes land, in the sidebar's quiet material tone.
                RoundedRectangle(cornerRadius: MCRadius.field, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .frame(width: width, height: height)
            }
        }
        .task(id: preview) {
            image = nil
            guard let store else { return }
            guard let file = await store.image(for: preview), !Task.isCancelled else { return }
            image = NSImage(contentsOf: file)
        }
    }
}
