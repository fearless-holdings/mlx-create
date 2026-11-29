import SwiftUI

/// The shared press state (W6): scale 0.97 and a slight darken while pressed. Reduce Motion keeps the darkening
/// and drops the scale. A modifier rather than a button style: the system styles are primitive styles and cannot
/// be wrapped, and this composition-free form leaves every button's own chrome, disabled styling and labels alone.
struct MCPressEffect: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pressed = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(reduceMotion || !pressed ? 1 : 0.97)
            .brightness(pressed ? -0.08 : 0)
            .animation(.easeOut(duration: 0.12), value: pressed)
            // Distance zero reads the mouse-down itself; simultaneous, so the button's own click is untouched.
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in pressed = true }
                    .onEnded { _ in pressed = false })
    }
}

extension View {
    func mcPressEffect() -> some View {
        modifier(MCPressEffect())
    }
}
