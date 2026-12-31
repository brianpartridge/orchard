import Foundation

/// The value of a characteristic, as text and, when it is one, as a number or
/// a string.
public struct CharacteristicValue: Equatable, Sendable {
  /// The value as the old HomeKit Browser showed and exported it.
  public var text: String
  /// The value of a number or a Boolean. A Boolean is 1 or 0.
  public var number: Double?
  /// The value of text.
  public var string: String?

  /// A value that HomeKit gave. Its ``text`` is `String(describing:)` of it,
  /// so it shows and exports as in the old app.
  public init(homeKitValue: Any) {
    text = String(describing: homeKitValue)
    switch homeKitValue {
    case let string as String:
      self.number = nil
      self.string = string
    case let number as NSNumber:
      self.number = number.doubleValue
      self.string = nil
    default:
      self.number = nil
      self.string = nil
    }
  }

  /// A value from a snapshot, which keeps only the text.
  public init(text: String) {
    self.text = text
    number = nil
    string = nil
  }
}
