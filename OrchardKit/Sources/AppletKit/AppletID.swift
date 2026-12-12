/// The permanent name of an applet, such as `counter`.
///
/// It is the host of the applet's deep links and the name of its sandbox
/// directory, so it allows only characters that are safe in both places.
public struct AppletID: RawRepresentable, Hashable, Sendable {
  public let rawValue: String

  /// Returns `nil` unless `rawValue` is a lowercase letter followed by
  /// lowercase letters, digits or hyphens, all ASCII.
  public init?(rawValue: String) {
    guard rawValue.wholeMatch(of: /[a-z][a-z0-9\-]*/) != nil else { return nil }
    self.rawValue = rawValue
  }
}
