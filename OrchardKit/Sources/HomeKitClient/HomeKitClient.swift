import Dependencies
import DependenciesMacros
import Foundation

/// HomeKit for an applet: the homes, and the values of characteristics. It has
/// no call that changes a home.
///
/// The live client starts HomeKit on its first call of ``homes`` or
/// ``watch``, never before. So the first HomeKit applet that opens asks for
/// access, and a launch of Orchard never does.
@DependencyClient
public struct HomeKitClient: Sendable {
  /// The first value comes when HomeKit first answers: it gave the homes, or
  /// it said that Orchard has no access. Then a new value comes for each
  /// change that HomeKit reports. A second caller gets the newest value at once.
  public var homes: @Sendable () -> AsyncStream<HomesUpdate> = { AsyncStream { $0.finish() } }
  /// Reads one value from the accessory.
  public var readValue: @Sendable (_ id: UUID) async throws -> CharacteristicValue?
  /// Reads each value first, then gives each change, until the caller stops
  /// reading. Two watchers of one characteristic share one notification.
  public var watch: @Sendable (_ ids: Set<UUID>) -> AsyncStream<CharacteristicUpdate> = { _ in
    AsyncStream { $0.finish() }
  }
}

extension HomeKitClient {
  /// The client of `hub`.
  static func live(hub: HomeKitHub) -> HomeKitClient {
    HomeKitClient(
      homes: { hub.homes() },
      readValue: { try await hub.readValue($0) },
      watch: { hub.watch($0) }
    )
  }
}

extension HomeKitClient: DependencyKey {
  /// The one hub of the process.
  public static var liveValue: HomeKitClient {
    .live(hub: .shared)
  }

  /// Fails a test that uses HomeKit without an override.
  public static var testValue: HomeKitClient {
    HomeKitClient()
  }
}

extension DependencyValues {
  /// HomeKit, read only.
  public var homeKit: HomeKitClient {
    get { self[HomeKitClient.self] }
    set { self[HomeKitClient.self] = newValue }
  }
}
