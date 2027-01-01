import Dependencies
import DependenciesMacros
import Foundation

/// A value to write to a characteristic: the Swift values that the old app
/// wrote.
public enum CharacteristicWrite: Equatable, Sendable {
  case bool(Bool)
  case int(Int)
  case double(Double)

  /// The value that HomeKit gets, as Swift's bridging gave it in the old app.
  /// A Boolean is 1 or 0.
  var number: NSNumber {
    switch self {
    case .bool(let value): NSNumber(value: value)
    case .int(let value): NSNumber(value: value)
    case .double(let value): NSNumber(value: value)
    }
  }
}

/// Why a write failed. It holds no name and no HomeKit type.
public enum HomeKitWriteError: Error, Equatable, Sendable {
  /// HomeKit lists no characteristic with the id, such as one of a removed
  /// accessory.
  case unknownCharacteristic
  /// HomeKit refused the write, or the accessory did not answer. `code` is
  /// the code of HomeKit's error.
  case failed(code: Int)
}

/// Writes to HomeKit, for Comfort Zone only.
///
/// It is its own client, not a part of ``HomeKitClient``, so that HomeKit
/// Browser cannot change a home. `Scripts/lint-sandbox.sh` refuses it outside
/// `HomeKitClient` and `ComfortZone`.
@DependencyClient
public struct HomeKitWriter: Sendable {
  /// Writes one characteristic. It throws ``HomeKitWriteError`` when HomeKit
  /// refuses or the accessory does not answer. After a write succeeds, each
  /// watcher of the characteristic gets the new value.
  public var write: @Sendable (_ id: UUID, _ value: CharacteristicWrite) async throws -> Void
}

extension HomeKitWriter {
  /// The writer of `hub`.
  static func live(hub: HomeKitHub) -> HomeKitWriter {
    HomeKitWriter(write: { try await hub.write($0, $1) })
  }
}

extension HomeKitWriter: DependencyKey {
  /// The one hub of the process, which ``HomeKitClient`` uses too.
  public static let liveValue = HomeKitWriter.live(hub: .shared)

  /// Fails a test that writes without an override.
  public static var testValue: HomeKitWriter {
    HomeKitWriter()
  }
}

extension DependencyValues {
  /// Writes to HomeKit. Only Comfort Zone uses it.
  public var homeKitWriter: HomeKitWriter {
    get { self[HomeKitWriter.self] }
    set { self[HomeKitWriter.self] = newValue }
  }
}
