import SwiftUI

extension View {
  /// Shows `content` over the whole view while `item` is not `nil`.
  ///
  /// The same on every platform. The view stays behind `content`, so
  /// `content` can shrink and show it, as the swipe that closes an applet
  /// does. While `content` shows, the view takes no taps, keyboard shortcuts
  /// or VoiceOver focus. Only the owner of `item` removes `content`: nothing
  /// in the system dismisses it, as it can dismiss a full-screen cover or a sheet.
  public func fullScreen<Item: Identifiable, Content: View>(
    item: Item?,
    @ViewBuilder content: (Item) -> Content
  ) -> some View {
    ZStack {
      disabled(item != nil)
        .accessibilityHidden(item != nil)
      if let item {
        content(item)
          .transition(.opacity)
          .zIndex(1)
      }
    }
  }
}
