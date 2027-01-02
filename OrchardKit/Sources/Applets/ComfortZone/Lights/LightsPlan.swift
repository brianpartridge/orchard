import Foundation
import HomeKitClient

/// A light of a zone: a lightbulb service of an accessory in one of its rooms.
struct ZoneLight: Equatable, Identifiable, Sendable {
  /// The lightbulb service's id.
  var id: UUID
  var roomID: UUID
  var accessoryID: UUID
  /// "<room> - <accessory>", as the old app showed it.
  var displayName: String
  var powerStateID: UUID?
  var brightnessID: UUID?

  /// Whether the light has a brightness.
  var canDim: Bool { brightnessID != nil }
}

/// The lights of a zone and the writes of a lights mode, as the old
/// `LightsController`.
enum LightsPlan {
  /// The lightbulb services of the zone's rooms, in `localizedStandardCompare`
  /// order of their display names, then by id, as the old `lightServices`
  /// found them.
  static func lights(in zone: DashboardZone) -> [ZoneLight] {
    zone.rooms.flatMap { room in
      room.accessories.flatMap { accessory in
        accessory.services.filter { $0.kind == .lightbulb }.map { service in
          ZoneLight(
            id: service.id,
            roomID: room.id,
            accessoryID: accessory.id,
            displayName: accessory.displayName,
            powerStateID: service.characteristic(.powerState)?.id,
            brightnessID: service.characteristic(.brightness)?.id
          )
        }
      }
    }
    .sortedByName(\.displayName, id: \.id)
  }

  /// The writes that apply `setting` to `lights`, grouped by room in the
  /// order of the rooms' first lights, and in each room in the order of
  /// `lights`. A room with no write is left out.
  ///
  /// Off writes power state off. On writes power state on, then brightness
  /// 100. Dim writes power state on, then the brightness. A characteristic
  /// that a light lacks is skipped, so Dim turns on a light that cannot dim.
  /// A mode that this build does not know writes nothing, and so does Dim
  /// with no brightness.
  static func writes(for setting: LightsSetting, lights: [ZoneLight]) -> [RoomWrites] {
    var rooms: [RoomWrites] = []
    for light in lights {
      let writes = writes(for: setting, light: light)
      guard !writes.isEmpty else { continue }
      if let index = rooms.firstIndex(where: { $0.roomID == light.roomID }) {
        rooms[index].writes += writes
      } else {
        rooms.append(RoomWrites(roomID: light.roomID, writes: writes))
      }
    }
    return rooms
  }

  private static func writes(for setting: LightsSetting, light: ZoneLight) -> [PlannedWrite] {
    let power: Bool
    let brightness: Int?
    switch LightsMode(rawValue: setting.mode.rawValue) {
    case .off:
      power = false
      brightness = nil
    case .on:
      power = true
      brightness = 100
    case .dim:
      guard let percent = setting.brightness else { return [] }
      power = true
      brightness = percent
    case .unknown:
      return []
    }
    return [
      light.powerStateID.map { write($0, .bool(power), light: light) },
      brightness.flatMap { percent in light.brightnessID.map { write($0, .int(percent), light: light) } },
    ]
    .compactMap { $0 }
  }

  private static func write(_ id: UUID, _ value: CharacteristicWrite, light: ZoneLight) -> PlannedWrite {
    PlannedWrite(
      characteristicID: id,
      value: value,
      accessoryID: light.accessoryID,
      accessoryDisplayName: light.displayName
    )
  }
}
