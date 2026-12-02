import AppKit
import SwiftUI

/// Chat mode (D54): the gallery fills the window and the chat container floats over its bottom. A large image takes
/// the grid's place while one is open. The container's measured height becomes the grid's bottom inset, so the last
/// row scrolls clear of it (R3), and the large image's bottom padding.
///
/// Until the first models refresh the window shows a small spinner; while the agent model is not installed the
/// setup screen fills it instead — no container, no gallery, no text box (D60, amended 2026-11-24).
struct ChatModeView: View {
    @Bindable var model: AppModel

    /// The container's height including its bottom gap, read back as the gallery inset and the large image's padding.
    @State private var containerHeight: CGFloat = 0
    /// Whether this view actually presented setup. The readiness announcement belongs only to that transition; on an
    /// already-set-up launch `chatReady` still passes false-to-true when the first refresh lands.
    @State private var showedSetup = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The zoom-from-source overlay (W6). `zoomFrame` is the overlay's current rect in window top-left space; it is
    // set to the source rect and then sprung to the fitted large frame. While it runs the large view itself is
    // opacity 0. `closeFrame` is the same machinery for closing back into the tile.
    @State private var zoomFrame: CGRect?
    @State private var zoomThumb: NSImage?
    @State private var zoomActive = false
    @State private var zoomSprung = false
    @State private var largeHidden = false
    @State private var lastLargeFrame: CGRect?
    @State private var closeFrame: CGRect?
    @State private var closeThumb: NSImage?
    /// The overlay's corner radius: the tile's at the source end, the large image's square corners at the
    /// destination, animated inside the same spring as the frame.
    @State private var zoomRadius: CGFloat = MCRadius.card
    @State private var closeRadius: CGFloat = 0

    var body: some View {
        Group {
            if !model.modelsLoaded {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !model.chat.chatReady {
                ChatSetupView(model: model)
                    .onAppear { showedSetup = true }
            } else {
                GeometryReader { geometry in
                    ZStack(alignment: .bottom) {
                        content
                        zoomOverlay
                        ChatContainer(model: model, windowHeight: geometry.size.height)
                            .padding(MCSpacing.section)
                            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                                containerHeight = height
                            }
                    }
                    .coordinateSpace(name: ChatModeSpace.coordinateSpace)
                    .onGeometryChange(for: CGPoint.self, of: { $0.frame(in: .global).origin }) { origin in
                        model.chatZStackOrigin = origin
                    }
                    .animation(
                        reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.35, dampingFraction: 1),
                        value: model.chat.largeImageID != nil)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // Chat becoming ready ends the setup screen, so the announcement lives here — on the setup view
        // itself it would be removed before it could post.
        .onChange(of: model.chat.chatReady) { _, ready in
            if ready, showedSetup {
                AccessibilityNotification.Announcement("Chat is ready.").post()
            }
        }
        .onChange(of: model.chat.largeImageID) { old, new in
            largeImageSwapped(from: old, to: new)
        }
        .onChange(of: model.chat.largeFittedFrame) { _, frame in
            if let frame {
                lastLargeFrame = frame
                landZoom(at: frame)
            }
        }
    }

    /// The large view's entrance (W6): it fades in scaling from 0.96 and closes with a fade — the fallback every
    /// open path shares, also what Reduce Motion gets as a plain crossfade at 0.15 s.
    private var largeTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.96)), removal: .opacity)
    }

    @ViewBuilder
    private var content: some View {
        if let imageID = model.chat.largeImageID {
            ChatLargeImage(model: model, imageID: imageID, bottomPadding: containerHeight, pictureHidden: largeHidden)
                .transition(largeTransition)
        } else {
            GalleryView(model: model, pending: model.pendingTiles, bottomInset: containerHeight)
        }
    }

    /// The open/close orchestration (W6). Opens spring the thumbnail from its source rect to the fitted large
    /// frame while the large view waits at opacity 0; closes spring it back into the tile when the tile is visible.
    /// A destination that does not report within about 100 ms falls back to the plain fade-scale entrance, and
    /// Reduce Motion never reaches here — the transitions handle it as crossfades.
    private func largeImageSwapped(from old: UUID?, to new: UUID?) {
        guard !reduceMotion else { return }
        if old == nil, let id = new {
            guard let source = model.chat.largeOpenSource, source.imageID == id, let rect = source.rect else { return }
            beginZoom(imageID: id, from: rect)
        } else if let closed = old, new == nil {
            // An open mid-flight is abandoned where it is.
            zoomActive = false
            zoomFrame = nil
            zoomThumb = nil
            zoomSprung = false
            largeHidden = false
            beginCloseZoom(closed)
        } else {
            // A step or a follow: no zoom, the plain swap.
            zoomActive = false
            zoomFrame = nil
            zoomThumb = nil
            zoomSprung = false
            largeHidden = false
        }
    }

    private func beginZoom(imageID: UUID, from rect: CGRect) {
        zoomFrame = rect
        zoomRadius = MCRadius.card
        zoomActive = true
        zoomSprung = false
        largeHidden = true
        zoomThumb = nil
        Task {
            zoomThumb = await thumbnail(for: imageID)
        }
        // The fitted frame normally arrives within a layout pass; without it the overlay is worse than the fallback.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            guard zoomActive, !zoomSprung else { return }
            zoomActive = false
            zoomFrame = nil
            zoomThumb = nil
            withAnimation(.easeInOut(duration: 0.15)) { largeHidden = false }
        }
    }

    private func landZoom(at frame: CGRect) {
        guard zoomActive, !zoomSprung else { return }
        zoomSprung = true
        withAnimation(.spring(response: 0.35, dampingFraction: 1)) {
            zoomFrame = frame
            zoomRadius = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard zoomSprung else { return }
            withAnimation(.easeInOut(duration: 0.12)) { largeHidden = false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                zoomActive = false
                zoomFrame = nil
                zoomThumb = nil
                zoomSprung = false
            }
        }
    }

    private func beginCloseZoom(_ closedID: UUID) {
        guard let frame = lastLargeFrame else { return }
        // The next run-loop turn: the grid has laid out again, so a visible tile answers its frame now.
        DispatchQueue.main.async {
            guard let tileRect = model.galleryTileFrame?(closedID) else { return }
            closeFrame = frame
            closeRadius = 0
            Task {
                closeThumb = await thumbnail(for: closedID)
            }
            // A turn later still: the overlay now exists at the large frame, so the spring has something to move.
            DispatchQueue.main.async {
                withAnimation(.spring(response: 0.35, dampingFraction: 1)) {
                    closeFrame = tileRect
                    closeRadius = MCRadius.card
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                closeFrame = nil
                closeThumb = nil
            }
        }
    }

    /// The tile's thumbnail bytes, as the strip draws them. Chat results can sit outside the loaded gallery page,
    /// so the strip cache and then the store answer before the zoom falls back to nothing.
    private func thumbnail(for imageID: UUID) async -> NSImage? {
        let record =
            model.galleryImages.first(where: { $0.id == imageID })
            ?? model.chat.resultImages.values.flatMap { $0 }.first(where: { $0.id == imageID })
        if let record {
            return NSImage(contentsOf: model.thumbnailURL(for: record))
        }
        guard let stored = try? await model.store.image(id: imageID) else { return nil }
        return NSImage(contentsOf: model.thumbnailURL(for: stored))
    }

    /// The overlay animating between a tile or thumbnail and the large view, in either direction (W6). It does not
    /// hit-test: the user is never meant to touch it.
    @ViewBuilder
    private var zoomOverlay: some View {
        if zoomActive, let frame = zoomFrame, let thumb = zoomThumb {
            Image(nsImage: thumb)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: frame.width, height: frame.height)
                .clipShape(RoundedRectangle(cornerRadius: zoomRadius, style: .continuous))
                .position(x: frame.midX, y: frame.midY)
                .allowsHitTesting(false)
        }
        if let frame = closeFrame, let thumb = closeThumb {
            Image(nsImage: thumb)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: frame.width, height: frame.height)
                .clipShape(RoundedRectangle(cornerRadius: closeRadius, style: .continuous))
                .position(x: frame.midX, y: frame.midY)
                .allowsHitTesting(false)
        }
    }
}
