import SwiftUI

extension ShapeStyle where Self == Color {
  /// The fill of a count badge, the same red as the app icon's badge.
  public static var badgeFill: Color { .red }

  /// The text on a count badge.
  public static var badgeText: Color { .white }

  /// The symbol on an applet tile, drawn on the applet's tint.
  public static var tileSymbol: Color { .white }

  /// The fill under a control while the pointer is over it.
  public static var pointerHighlight: Color { .primary.opacity(0.08) }
}
