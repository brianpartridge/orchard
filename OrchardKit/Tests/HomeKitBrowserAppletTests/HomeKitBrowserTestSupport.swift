import Dependencies
import Foundation
import HomeKitClient
@_spi(AppletHost) import Platform

/// The time of a move aside in tests: 12 December 2026, 08:10 UTC.
let movedAt = Date(timeIntervalSince1970: 1_797_063_000)

/// HomeKit Browser's own key-value store, as the shell gives it, in a new
/// temporary suite. A value that does not decode moves aside at ``movedAt``.
func homeKitBrowserKeyValueStore() -> KeyValueStore {
  withDependencies {
    $0.date.now = movedAt
    $0.uuid = .incrementing
    $0.scope(to: "homekitbrowser")
  } operation: {
    @Dependency(\.keyValueStore) var store
    return store
  }
}

/// The home that the key-value store keeps, or `nil`.
func savedHomeID(in store: KeyValueStore) -> UUID? {
  store.value(forKey: "selection.v1", default: HomeSelectionJSON?.none)?.homeID
}

/// `selection.v1` as JSON, written here and not with the applet's type, so
/// a change of the stored format fails the tests.
struct HomeSelectionJSON: Codable, Equatable {
  var homeID: UUID
}

/// Invented homes, with fixed ids.
enum TestHomes {
  static let mapleID = UUID(uuidString: "00000000-0000-0000-0000-00000000A001")!
  static let birchID = UUID(uuidString: "00000000-0000-0000-0000-00000000A002")!
  static let cedarID = UUID(uuidString: "00000000-0000-0000-0000-00000000A003")!

  static func maple(isPrimary: Bool = false) -> Home {
    home(id: mapleID, name: "Maple House", isPrimary: isPrimary)
  }

  static func birch(isPrimary: Bool = false) -> Home {
    home(id: birchID, name: "Birch Cottage", isPrimary: isPrimary)
  }

  static func cedar(isPrimary: Bool = false) -> Home {
    home(id: cedarID, name: "Cedar Cabin", isPrimary: isPrimary)
  }

  private static func home(id: UUID, name: String, isPrimary: Bool) -> Home {
    Home(
      id: id,
      name: name,
      isPrimary: isPrimary,
      currentUserName: nil,
      rooms: [],
      zones: [],
      accessories: []
    )
  }
}
