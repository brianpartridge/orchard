import SwiftUI

extension View {
  /// Highlights the view while a pointer is over it: a trackpad or mouse on iPad,
  /// and always on the Mac.
  ///
  /// Every component in this module uses it, and an applet uses it on its own buttons.
  /// It changes only the look, never the area that takes a tap or a pointer: give the
  /// view a `contentShape` for that, so it is the same on every platform.
  public func pointerHover() -> some View {
    modifier(PointerHover())
  }
}

private struct PointerHover: ViewModifier {
  // `hoverEffect` draws nothing on Mac Catalyst and does not exist on macOS,
  // so the Mac follows the pointer itself.
  #if targetEnvironment(macCatalyst) || os(macOS)
    @State private var isHovering = false

    func body(content: Content) -> some View {
      content
        .background(
          isHovering ? .pointerHighlight : Color.clear,
          in: .rect(cornerRadius: Spacing.cornerRadius)
        )
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovering)
    }
  #else
    func body(content: Content) -> some View {
      content
        .contentShape(.hoverEffect, .rect(cornerRadius: Spacing.cornerRadius))
        .hoverEffect(.highlight)
    }
  #endif
}
