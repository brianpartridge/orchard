import SwiftUI

extension View {
  /// The fill and border of a summary card in `tint`, such as a card of a
  /// zone: a light wash of the tint, with a stronger edge.
  public func tintedCard(_ tint: Color, cornerRadius: CGFloat) -> some View {
    let shape = RoundedRectangle(cornerRadius: cornerRadius)
    return
      self
      .background(shape.fill(tint.opacity(0.12)))
      .overlay(shape.strokeBorder(tint.opacity(0.35), lineWidth: 1))
      .clipShape(shape)
  }

  /// The fill and border of a group of content on a plain background, such
  /// as a zone and its cards.
  public func groupPanel() -> some View {
    let shape = RoundedRectangle(cornerRadius: Spacing.groupCornerRadius)
    return
      self
      .background(shape.fill(.background.secondary))
      .overlay(shape.strokeBorder(.separator, lineWidth: 0.5))
  }
}
