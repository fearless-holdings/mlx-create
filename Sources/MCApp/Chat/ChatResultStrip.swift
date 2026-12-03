import MCLibrary
import SwiftUI

/// The row of result thumbnails under a `.result` message's sentence (W1, D62): the job's images in the order they were
/// made, at their own aspect. An edition may cap the row and end it with its own chip (D69). Images the job has not saved yet
/// are `MakingPlaceholder`s at the requested aspect while it runs; a deleted image drops out, and a failed or stopped
/// job shows only what it saved. Nothing here names the prompt, the model or a size (D56a).
struct ChatResultStrip: View {
    let model: AppModel
    let jobID: UUID

    private var chat: ChatModel { model.chat }

    /// Aspect ratios the strip lays out beyond are clamped to these, as the grid's are (D64's limit, applied early).
    private static let maxAspect: CGFloat = 2.5

    var body: some View {
        let images = chat.resultImages[jobID] ?? []
        let job = chat.resultJobs[jobID]
        let isLive = job.map { [.queued, .running, .paused].contains($0.status) } ?? false
        let unsaved = isLive ? max(0, (job?.batchCount ?? images.count) - images.count) : 0
        let overflow = model.extensions.generation.resultStripOverflow
        let visible = overflow.map { max($0.visibleCount, 0) } ?? images.count
        if !images.isEmpty || unsaved > 0 {
            HStack(spacing: MCSpacing.regular) {
                ForEach(Array(images.prefix(visible).enumerated()), id: \.element.id) { index, image in
                    thumbButton(image: image, index: index, total: images.count)
                }
                if let overflow, images.count > visible {
                    overflowChip(overflow, hidden: Array(images.dropFirst(visible)))
                }
                if unsaved > 0, let job {
                    placeholders(job: job, count: unsaved)
                }
            }
            .frame(height: MCSize.chatResultThumbHeight)
        }
    }

    /// One saved image: a button that opens it large exactly as a gallery click in Chat mode does (D62).
    private func thumbButton(image: LibraryImage, index: Int, total: Int) -> some View {
        Button {
            model.selectGalleryImage(image.id, click: .plain)
            model.chat.openLarge(image.id, rect: model.chat.stripFrames[image.id])
        } label: {
            Color.clear
                .overlay {
                    AsyncImage(url: model.thumbnailURL(for: image)) { phase in
                        switch phase {
                        case .success(let picture):
                            picture.resizable().scaledToFill()
                        case .failure:
                            Image(systemName: "photo").foregroundStyle(.secondary)
                        default:
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .frame(width: width(aspect: aspect(of: image)))
                .clipShape(RoundedRectangle(cornerRadius: MCRadius.card))
                .contentShape(RoundedRectangle(cornerRadius: MCRadius.card))
        }
        .buttonStyle(.plain)
        .frame(minWidth: MCSize.minHitTarget, minHeight: MCSize.minHitTarget)
        .accessibilityLabel("Image \(index + 1) of \(total)")
        .accessibilityHint("Opens large")
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(ChatModeSpace.coordinateSpace)) }) { frame in
            model.chat.stripFrames[image.id] = frame
        }
        .onDisappear { model.chat.stripFrames[image.id] = nil }
    }

    /// The edition's chip past the visible thumbnails; it opens the first hidden image large (D62, D69). Its frame is the
    /// zoom's source rect while that image has no measured thumbnail.
    private func overflowChip(_ overflow: ResultStripOverflow, hidden: [LibraryImage]) -> some View {
        overflow.chip(hidden) {
            guard let first = hidden.first else { return }
            model.selectGalleryImage(first.id, click: .plain)
            model.chat.openLarge(first.id, rect: model.chat.stripFrames[first.id] ?? model.chat.stripOverflowFrames[jobID])
        }
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(ChatModeSpace.coordinateSpace)) }) { frame in
            model.chat.stripOverflowFrames[jobID] = frame
        }
        .onDisappear { model.chat.stripOverflowFrames[jobID] = nil }
    }

    /// The placeholders of the images still to make, in making order left to right. `pendingTiles` is newest-first for
    /// the grid, so per job it is reversed back into making order; the live tile carries the ring and time left.
    @ViewBuilder
    private func placeholders(job: Job, count: Int) -> some View {
        let tiles = model.pendingTiles.filter { $0.jobID == job.id }.reversed()
        if tiles.isEmpty {
            // Tiles only exist in Chat mode's grid data, which a reload can lag; one plain placeholder per image left.
            ForEach(0..<count, id: \.self) { _ in
                MakingPlaceholder(
                    aspectRatio: aspect(width: job.request.width, height: job.request.height),
                    state: .waiting
                )
                .frame(width: width(aspect: aspect(width: job.request.width, height: job.request.height)))
                .clipShape(RoundedRectangle(cornerRadius: MCRadius.card))
            }
        } else {
            ForEach(Array(tiles), id: \.id) { tile in
                PendingTileCell(tile: tile)
                    .frame(width: width(aspect: aspect(width: tile.width, height: tile.height)))
                    .clipShape(RoundedRectangle(cornerRadius: MCRadius.card))
            }
        }
    }

    private func aspect(of image: LibraryImage) -> CGFloat {
        aspect(width: image.width, height: image.height)
    }

    private func aspect(width: Int, height: Int) -> CGFloat {
        guard width > 0, height > 0 else { return 1 }
        return CGFloat(width) / CGFloat(height)
    }

    /// The width a strip item of `aspect` takes at the fixed height, clamped to the 1:2.5–2.5:1 band.
    private func width(aspect: CGFloat) -> CGFloat {
        let clamped = min(max(aspect, 1 / Self.maxAspect), Self.maxAspect)
        return MCSize.chatResultThumbHeight * clamped
    }
}
