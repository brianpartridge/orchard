import Dependencies
import Foundation
import HomeKitClient
import Testing

@testable import ComfortZoneApplet

/// Small zones for a test of one climate rule, beside the invented home.
enum ClimateTestZones {
  static let homeID = UUID(9000)
  static let zoneID = UUID(9001)

  /// A zone "Annex" of rooms with `accessories`, each room in order. The
  /// rooms' ids are 9101, 9102, and so on.
  static func zone(_ rooms: [(name: String, accessories: [Accessory])]) throws -> DashboardZone {
    let homeRooms = rooms.enumerated().map { index, room in
      Room(id: UUID(9101 + index), name: room.name, accessoryIDs: room.accessories.map(\.id))
    }
    let home = Home(
      id: homeID,
      name: "Test Home",
      isPrimary: true,
      currentUserName: nil,
      rooms: homeRooms,
      zones: [Zone(id: zoneID, name: "Annex", roomIDs: homeRooms.map(\.id))],
      accessories: rooms.flatMap(\.accessories)
    )
    return try #require(DashboardZones.zones(in: home).first)
  }

  /// The climate accessories of a zone of one room "Annex".
  static func accessories(_ accessories: [Accessory]) throws -> [ClimateAccessory] {
    ClimateClassifier.accessories(in: try zone([("Annex", accessories)]))
  }

  static func thermostat(_ id: Int, _ name: String, characteristics: [CharacteristicKind]) -> Accessory {
    accessory(id, name, .thermostat, characteristics)
  }

  static func fan(_ id: Int, _ name: String, characteristics: [CharacteristicKind]) -> Accessory {
    accessory(id, name, .fan, characteristics)
  }

  static func `switch`(_ id: Int, _ name: String) -> Accessory {
    accessory(id, name, .switch, [.powerState])
  }

  /// An accessory `id` with one service `id * 10` of `kind`, whose
  /// characteristics are `id * 10 + 1`, `id * 10 + 2`, and so on.
  static func accessory(
    _ id: Int,
    _ name: String,
    _ kind: ServiceKind,
    _ characteristics: [CharacteristicKind]
  ) -> Accessory {
    InventedHome.accessory(
      UUID(id),
      name,
      room: nil,
      services: [service(id * 10, kind, characteristics)]
    )
  }

  /// A service `id` of `kind`, whose characteristics are `id + 1`, `id + 2`,
  /// and so on.
  static func service(_ id: Int, _ kind: ServiceKind, _ characteristics: [CharacteristicKind]) -> Service {
    InventedHome.service(
      id,
      kind,
      characteristics.enumerated().map { index, kind in
        InventedHome.characteristic(UUID(id + 1 + index), kind, 0)
      }
    )
  }
}
