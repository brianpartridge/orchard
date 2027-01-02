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

  /// The name of a group, such as a zone, in the header of its section.
  public static var groupTitle: Font { .headline }

  /// A symbol beside the name of a group.
  public static var groupSymbol: Font { .title3 }

  /// A small control or mark in the header of a group, such as a chevron.
  public static var groupAccessory: Font { .callout.weight(.semibold) }

  /// The large number or temperature on a summary card.
  public static var cardValue: Font { .system(.largeTitle, design: .rounded, weight: .semibold) }

  /// The symbol at the top of a summary card.
  public static var cardSymbol: Font { .title.weight(.semibold) }

  /// The symbol of a summary card that shows only its symbol.
  public static var cardSymbolSmall: Font { .title3.weight(.semibold) }

  /// The line under the value of a summary card, such as "of 5 on".
  public static var cardCaption: Font { .subheadline }

  /// The state on a summary card, such as "Heating".
  public static var cardState: Font { .subheadline.weight(.medium) }

  /// The names and counts in the body of a summary card.
  public static var cardDetail: Font { .footnote }

  /// "+3 more" after the names on a summary card.
  public static var cardMore: Font { .footnote.weight(.medium) }

  /// A warning on a summary card, such as "1 jammed".
  public static var cardWarning: Font { .footnote.weight(.semibold) }
}
