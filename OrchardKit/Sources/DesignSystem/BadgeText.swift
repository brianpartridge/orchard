/// The text inside a badge, such as the count on an applet tile.
public enum BadgeText {
  /// The largest count that a badge shows as a number.
  public static let largestShownCount = 99

  /// `nil` for zero or less, so no badge shows. The count itself up to 99,
  /// and "99+" above that, so the badge stays small.
  public static func text(for count: Int) -> String? {
    guard count > 0 else { return nil }
    guard count <= largestShownCount else { return "\(largestShownCount)+" }
    return String(count)
  }
}
