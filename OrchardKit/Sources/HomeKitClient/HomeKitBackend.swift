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
/// Its one call that changes a home is ``write``, which only
/// ``HomeKitWriter`` reaches.
struct HomeKitBackend: Sendable {
  /// Starts HomeKit, and gives each event from then on. The hub calls it once.
  var start: @Sendable () -> AsyncStream<HomeKitEvent>
  /// Reads one value from the accessory. `nil` when it has none.
  var read: @Sendable (_ id: UUID) async throws -> CharacteristicValue?
  /// Turns HomeKit's notification of changes of one characteristic on or off.
  var setNotifications: @Sendable (_ id: UUID, _ isOn: Bool) async throws -> Void
  /// Writes one characteristic.
  var write: @Sendable (_ id: UUID, _ value: CharacteristicWrite) async throws(HomeKitWriteError) -> Void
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
    setNotifications: { _, _ in throw Unavailable() },
    // With no HomeKit, no characteristic is known.
    write: { _, _ throws(HomeKitWriteError) in throw .unknownCharacteristic }
  )

  /// HomeKit itself, when the build has it: the app's `Info.plist` has
  /// `OrchardHomeKit` = `YES`. Otherwise, and on the macOS host, it is
  /// ``unavailable``.
  ///
  /// Making it makes no home manager. ``start`` does, once. A `static let`,
  /// so the process has one.
  static let live: HomeKitBackend = {
    #if canImport(HomeKit)
      guard HomeKitFlag.isOn(in: Bundle.main.infoDictionary) else { return .unavailable }
      let homeKit = LiveHomeKit()
      return HomeKitBackend(
        start: {
          let (events, continuation) = AsyncStream.makeStream(of: HomeKitEvent.self)
          Task { @MainActor in homeKit.start(continuation) }
          return events
        },
        read: { try await homeKit.read($0) },
        setNotifications: { try await homeKit.setNotifications($0, $1) },
        write: { id, value throws(HomeKitWriteError) in try await homeKit.write(id, value) }
      )
    #else
      return .unavailable
    #endif
  }()
}
