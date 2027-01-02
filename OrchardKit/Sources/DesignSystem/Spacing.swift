import CoreGraphics

/// The gaps between and around views, in points.
public enum Spacing {
  public static let xxSmall: CGFloat = 2
  public static let xSmall: CGFloat = 4
  public static let small: CGFloat = 8
  public static let medium: CGFloat = 12
  public static let large: CGFloat = 16
  public static let xLarge: CGFloat = 24

  /// The corner radius of tiles, banners and hover highlights.
  public static let cornerRadius: CGFloat = 12

  /// The corner radius of a group panel, such as a zone and its cards.
  public static let groupCornerRadius: CGFloat = 14

  /// The corner radius of a full summary card.
  public static let cardCornerRadius: CGFloat = 22
}
