import SwiftUI

// Every font here is a text style, so it follows Dynamic Type.
extension Font {
  /// The applet's name under its tile.
  public static var tileTitle: Font { .footnote.weight(.medium) }

  /// The symbol on an applet tile.
  public static var tileSymbol: Font { .title }

  /// The count in a badge.
  public static var badge: Font { .caption2.weight(.bold).monospacedDigit() }

  /// The message in a banner.
  public static var banner: Font { .subheadline.weight(.medium) }
}
