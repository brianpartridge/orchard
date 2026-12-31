import Foundation

/// Something that HomeKit reports.
enum HomeKitEvent: Equatable, Sendable {
  /// HomeKit gave the homes, or said what access Orchard has.
  case homes(HomesUpdate)
  /// A characteristic has a new value.
  case value(CharacteristicUpdate)
}

/// The calls that reach HomeKit. ``HomeKitHub`` makes them; a test gives an
/// in-memory one.
///
/// It has no call that changes a home.
struct HomeKitBackend: Sendable {
  /// Starts HomeKit, and gives each event from then on. The hub calls it once.
  var start: @Sendable () -> AsyncStream<HomeKitEvent>
  /// Reads one value from the accessory. `nil` when it has none.
  var read: @Sendable (_ id: UUID) async throws -> CharacteristicValue?
  /// Turns HomeKit's notification of changes of one characteristic on or off.
  var setNotifications: @Sendable (_ id: UUID, _ isOn: Bool) async throws -> Void
}

extension HomeKitBackend {
  /// The error of a backend with no HomeKit.
  struct Unavailable: Error {}

  /// A build with no HomeKit: it has no access, and no home.
  static let unavailable = HomeKitBackend(
    start: {
      AsyncStream { continuation in
        continuation.yield(.homes(HomesUpdate(access: .restricted, homes: [])))
        continuation.finish()
      }
    },
    read: { _ in throw Unavailable() },
    setNotifications: { _, _ in throw Unavailable() }
  )
}
