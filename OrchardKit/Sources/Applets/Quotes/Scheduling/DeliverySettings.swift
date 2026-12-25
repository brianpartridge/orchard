import Foundation

/// When the morning quote arrives, kept as `settings.v1` in Quotes' key-value
/// suite.
struct DeliverySettings: Codable, Equatable, Sendable {
  /// The key in Quotes' key-value suite.
  static let key = "settings.v1"

  /// Whether Quotes schedules its notifications. Off until the user turns it on.
  var isOn = false
  /// The local time of each notification.
  var time = DeliveryTime.default
}

/// An hour and a minute of the day, in the device's time zone.
struct DeliveryTime: Codable, Hashable, Sendable {
  /// 08:00.
  static let `default` = DeliveryTime(validHour: 8, minute: 0)

  /// 0 to 23.
  let hour: Int
  /// 0 to 59.
  let minute: Int

  /// A time of the day, or `nil` for an hour or a minute outside it.
  init?(hour: Int, minute: Int) {
    guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
    self.init(validHour: hour, minute: minute)
  }

  private init(validHour hour: Int, minute: Int) {
    self.hour = hour
    self.minute = minute
  }

  private enum CodingKeys: String, CodingKey {
    case hour
    case minute
  }

  /// A stored time outside the day does not decode, so the key-value store
  /// keeps it aside and Quotes uses the default.
  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let hour = try container.decode(Int.self, forKey: .hour)
    let minute = try container.decode(Int.self, forKey: .minute)
    guard let time = DeliveryTime(hour: hour, minute: minute) else {
      throw DecodingError.dataCorruptedError(
        forKey: .hour,
        in: container,
        debugDescription: "\(hour):\(minute) is not a time of the day"
      )
    }
    self = time
  }
}
