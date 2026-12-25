import Dependencies
import Foundation
import Platform
import Testing

@testable import QuotesApplet

@Suite
struct DeliverySettingsTests {
  /// Quotes' key-value suite, kept for the whole test.
  let store = quotesKeyValueStore()

  /// `settings.v1` as a build could write it, with any numbers.
  struct StoredSettings: Codable, Equatable {
    struct Time: Codable, Equatable {
      var hour: Int
      var minute: Int
    }
    var isOn: Bool
    var time: Time
  }

  func read() -> DeliverySettings {
    withDependencies {
      $0.date.now = Date(timeIntervalSince1970: 1_800_000_000)
      $0.uuid = .incrementing
    } operation: {
      store.value(forKey: DeliverySettings.key, default: DeliverySettings())
    }
  }

  @Test
  func theDefaultIsOffAtEight() throws {
    #expect(
      DeliverySettings()
        == DeliverySettings(isOn: false, time: try #require(DeliveryTime(hour: 8, minute: 0)))
    )
    #expect(read() == DeliverySettings())
  }

  @Test
  func aStoredTimeRoundTrips() throws {
    let settings = DeliverySettings(isOn: true, time: try #require(DeliveryTime(hour: 6, minute: 45)))
    try store.set(settings, forKey: DeliverySettings.key)

    #expect(read() == settings)
  }

  @Test
  func aStoredTimeOutsideTheDayIsKeptAside() throws {
    try store.set(StoredSettings(isOn: true, time: .init(hour: 25, minute: 0)), forKey: DeliverySettings.key)

    #expect(read() == DeliverySettings())
    // The bad value moved aside, so the key is empty now.
    let none = StoredSettings(isOn: false, time: .init(hour: 0, minute: 0))
    #expect(store.value(forKey: DeliverySettings.key, default: none) == none)
  }
}
