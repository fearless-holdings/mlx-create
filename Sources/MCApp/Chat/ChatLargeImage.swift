import MCLibrary
import SwiftUI

/// A gallery image shown large in place of the grid (R4): fit inside the window, padded from the chat container below,
/// with Close top-leading. Esc closes it through the button's `.cancelAction` shortcut. An image that can no longer be
/// found closes the view itself — it was deleted.
struct ChatLargeImage: View {
    let model: AppModel
    let imageID: UUID
    /// The chat container's height, so the image's lower edge clears it.
    let bottomPadding: CGFloat
    /// True while the entrance zoom's overlay is travelling (W6): only the picture hides — the backdrop and Close
    /// fade in with the zoom — until the overlay lands and the picture fades in over it.
    var pictureHidden: Bool = false

    /// The gallery record, or the store's answer when the image is not in the loaded page.
    @State private var image: LibraryImage?
    /// The image view's letterboxed container frame, kept so an aspect change can refit even when the frame does not move.
    @State private var containerFrame: CGRect?
    /// The view takes focus so ← and → step through the gallery (P09); Esc still reaches Close.
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let image {
                SelectedImageView(model: model, image: image)
                    .opacity(pictureHidden ? 0 : 1)
                    // The zoom overlay targets the fitted image, not the letterboxed container (W6).
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(ChatModeSpace.coordinateSpace)) }) { frame in
                        containerFrame = frame
                        model.chat.largeFittedFrame = Self.fitted(frame: frame, image: image)
                    }
                    .onChange(of: image) { _, new in
                        guard let containerFrame else { return }
                        model.chat.largeFittedFrame = Self.fitted(frame: containerFrame, image: new)
                    }
                    .shadow(
                        color: MCTone.imageShadow.opacity(
                            colorScheme == .dark ? MCShadow.imageOpacityDark : MCShadow.imageOpacityLight),
                        radius: MCShadow.imageRadius,
                        y: MCShadow.imageY
                    )
            }
            Button {
                model.chat.largeImageID = nil
            } label: {
                Label("Close", systemImage: "xmark")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 13, weight: .semibold))
                    // no token: the close glyph is sized for the fixed round button.
                    .frame(width: MCSize.minHitTarget, height: MCSize.minHitTarget)
                    .background(.regularMaterial, in: Circle())
                    .contentShape(Circle())
            }
            // A plain button here reports its element with the container's frame; borderless keeps it 28 pt.
            .buttonStyle(.borderless)
            .keyboardShortcut(.cancelAction)
            .padding(MCSpacing.section)
        }
        .padding(MCSpacing.section)
        .padding(.bottom, bottomPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MCTone.studio)
        // .focusable() would merge the children's accessibility into one element that reports the container's frame.
        .accessibilityElement(children: .contain)
        .focusable()
        // Focus is needed for ← →, but the system ring reads as a mistake over the picture.
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(keys: [.leftArrow, .rightArrow], phases: .down) { press in
            Task { await model.stepImageSelection(from: imageID, by: press.key == .leftArrow ? -1 : 1) }
            return .handled
        }
        // Focus once, on appear: a new image landing in the open view must not pull focus out of the Chat input,
        // and an auto-opened view (D63) never takes it — the user is typing in the input, not looking for keys here.
        // Esc still reaches Close through the button's `.cancelAction`.
        .onAppear { if !model.chat.largeOpenedAutomatically { focused = true } }
        .task(id: imageID) { await resolve() }
        .onDisappear { model.chat.largeFittedFrame = nil }
        // A delete or a filter change can take the image out of the loaded page; re-resolve closes the view then.
        .onChange(of: model.galleryImages) { Task { await resolve() } }
    }

    /// Finds the image the id names: the loaded gallery first, then the store. Not found means the image is gone, so
    /// the large view closes.
    private func resolve() async {
        if let shown = model.galleryImages.first(where: { $0.id == imageID }) {
            image = shown
            return
        }
        image = try? await model.store.image(id: imageID)
        if image == nil {
            model.chat.largeImageID = nil
        }
    }
}

extension ChatLargeImage {
    /// The aspect-fit rect of the image inside its container frame, both in the same coordinate space.
    static func fitted(frame: CGRect, image: LibraryImage) -> CGRect {
        guard image.height > 0, frame.height > 0, frame.width > 0 else { return frame }
        let imageAspect = CGFloat(image.width) / CGFloat(image.height)
        let frameAspect = frame.width / frame.height
        if imageAspect > frameAspect {
            let height = frame.width / imageAspect
            return CGRect(x: frame.minX, y: frame.midY - height / 2, width: frame.width, height: height)
        }
        let width = frame.height * imageAspect
        return CGRect(x: frame.midX - width / 2, y: frame.minY, width: width, height: frame.height)
    }
}
