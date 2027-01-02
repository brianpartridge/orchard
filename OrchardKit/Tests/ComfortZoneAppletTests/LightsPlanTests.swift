import Foundation
import HomeKitClient
import Testing

@testable import ComfortZoneApplet

/// The lights of a zone and the writes of each lights mode. The rules are
/// *Lights* in `docs/plans/0003-comfort-zone.md`.
@Suite struct LightsPlanTests {
  typealias A = InventedHome.AccessoryID
  typealias C = InventedHome.CharacteristicID
  typealias R = InventedHome.RoomID
  typealias ZoneID = InventedHome.ZoneID

  func plan(_ setting: LightsSetting, _ zoneID: UUID) throws -> [RoomWrites] {
    LightsPlan.writes(for: setting, lights: LightsPlan.lights(in: try InventedHome.zone(zoneID)))
  }

  func kitchenLight(_ id: UUID, _ value: CharacteristicWrite) -> PlannedWrite {
    PlannedWrite(
      characteristicID: id,
      value: value,
      accessoryID: A.kitchenLight,
      accessoryDisplayName: "Kitchen - Kitchen Light"
    )
  }

  func pantryLight(_ value: CharacteristicWrite) -> PlannedWrite {
    PlannedWrite(
      characteristicID: C.pantryLightPower,
      value: value,
      accessoryID: A.pantryLight,
      accessoryDisplayName: "Kitchen - Pantry Light"
    )
  }

  func bedsideLamp(_ id: UUID, _ value: CharacteristicWrite) -> PlannedWrite {
    PlannedWrite(
      characteristicID: id,
      value: value,
      accessoryID: A.bedsideLamp,
      accessoryDisplayName: "Bedroom - Bedside Lamp"
    )
  }

  @Test
  func theLightsAreInDisplayNameOrder() throws {
    let lights = LightsPlan.lights(in: try InventedHome.zone(ZoneID.downstairs))

    #expect(lights.map(\.displayName) == ["Kitchen - Kitchen Light", "Kitchen - Pantry Light"])
    #expect(lights.map(\.canDim) == [true, false])
  }

  @Test
  func offTurnsEachLightOff() throws {
    #expect(
      try plan(LightsSetting(mode: .off), ZoneID.downstairs) == [
        RoomWrites(
          roomID: R.kitchen,
          writes: [kitchenLight(C.kitchenLightPower, .bool(false)), pantryLight(.bool(false))]
        )
      ]
    )
  }

  @Test
  func onSetsFullBrightness() throws {
    #expect(
      try plan(LightsSetting(mode: .on), ZoneID.upstairs) == [
        RoomWrites(
          roomID: R.bedroom,
          writes: [
            bedsideLamp(C.bedsideLampPower, .bool(true)), bedsideLamp(C.bedsideLampBrightness, .int(100)),
          ]
        )
      ]
    )
  }

  @Test
  func dimSetsTheBrightness() throws {
    #expect(
      try plan(LightsSetting(mode: .dim, brightness: 40), ZoneID.upstairs) == [
        RoomWrites(
          roomID: R.bedroom,
          writes: [
            bedsideLamp(C.bedsideLampPower, .bool(true)), bedsideLamp(C.bedsideLampBrightness, .int(40)),
          ]
        )
      ]
    )
  }

  @Test
  func dimTurnsOnALightThatCannotDim() throws {
    #expect(
      try plan(LightsSetting(mode: .dim, brightness: 40), ZoneID.downstairs) == [
        RoomWrites(
          roomID: R.kitchen,
          writes: [
            kitchenLight(C.kitchenLightPower, .bool(true)),
            kitchenLight(C.kitchenLightBrightness, .int(40)),
            pantryLight(.bool(true)),
          ]
        )
      ]
    )
  }

  @Test
  func aZoneWithNoLightHasNoWrites() throws {
    #expect(try plan(LightsSetting(mode: .on), ZoneID.garden) == [])
  }

  @Test
  func aModeThatThisBuildDoesNotKnowWritesNothing() throws {
    #expect(try plan(LightsSetting(mode: .unknown("party")), ZoneID.downstairs) == [])
  }
}
