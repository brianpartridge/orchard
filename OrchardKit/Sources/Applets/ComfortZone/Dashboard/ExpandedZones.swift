import Foundation
import Platform

/// The zones that the user expanded, kept as `expandedZones.v1` in the
/// applet's key-value store. It never syncs, because HomeKit ids differ on
/// each device. It holds the zones of every home.
struct ExpandedZones: Codable, Equatable, Sendable {
  /// The key in the applet's key-value store.
  static let key = "expandedZones.v1"

  /// In the order of their text, so that a save of the same zones writes the
  /// same value.
  var zoneIDs: [UUID]

  init(_ ids: Set<UUID>) {
    zoneIDs = ids.sorted { $0.uuidString < $1.uuidString }
  }

  /// The expanded zones in `store`. A value that does not decode moves aside,
  /// and every zone starts collapsed.
  static func load(from store: KeyValueStore) -> Set<UUID> {
    Set(store.value(forKey: key, default: ExpandedZones?.none)?.zoneIDs ?? [])
  }
}
