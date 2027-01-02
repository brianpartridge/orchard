import Dependencies
import Foundation
import HomeKitClient
import Testing

@testable import ComfortZoneApplet

@Suite struct DashboardZonesTests {
  typealias C = InventedHome.CharacteristicID

  @Test func aZoneHasItsRoomsInOrder() throws {
    var home = InventedHome.home()
    // A room and an accessory that the home no longer has are left out.
    home.zones[0].roomIDs.insert(UUID(9001), at: 1)
    home.rooms[2].accessoryIDs.insert(UUID(9002), at: 0)

    let downstairs = try #require(DashboardZones.zones(in: home).first)

    #expect(downstairs.name == "Downstairs")
    #expect(downstairs.rooms.map(\.name) == ["Lounge", "Kitchen", "Hall"])
    #expect(
      downstairs.accessories.map(\.name) == [
        "Lounge Heat Pump", "Lounge Heat Pump Fan Mode",
        "Kitchen Radiator", "Kitchen Light", "Pantry Light",
        "Hall Mini Split", "Hall Mini Split Fan", "Fan Only Mode",
      ]
    )
  }

  @Test func aZoneWithNoCardIsLeftOut() {
    let zones = DashboardZones.zones(in: InventedHome.home())

    #expect(zones.map(\.name) == ["Downstairs", "Upstairs", "Garden", "Entry"])
  }

  @Test func cardsComeInTheirOrder() {
    var home = InventedHome.home()
    // A zone with every kind: Downstairs with the shed and the porch.
    home.zones[0].roomIDs = [InventedHome.RoomID.porch, InventedHome.RoomID.shed] + home.zones[0].roomIDs

    let zones = DashboardZones.zones(in: home)

    #expect(
      zones.map { $0.cards.map(\.kind) } == [
        [.climate, .lights, .valves, .locks], [.climate, .lights], [.valves], [.locks],
      ]
    )
  }

  @Test func aDisplayNameHasTheRoom() throws {
    let downstairs = try InventedHome.zone(InventedHome.ZoneID.downstairs)

    #expect(
      downstairs.accessories.first { $0.id == InventedHome.AccessoryID.kitchenLight }?.displayName
        == "Kitchen - Kitchen Light"
    )
  }

  @Test func eachCardWatchesItsCharacteristics() throws {
    let downstairs = try InventedHome.zone(InventedHome.ZoneID.downstairs)
    let garden = try InventedHome.zone(InventedHome.ZoneID.garden)
    let entry = try InventedHome.zone(InventedHome.ZoneID.entry)

    #expect(
      downstairs.cards == [
        ZoneCard(
          kind: .climate,
          watchedIDs: [
            C.loungeCurrentTemperature, C.loungeCurrentHeatingCooling,
            C.loungeTargetTemperature, C.loungeTargetHeatingCooling,
            C.kitchenCurrentTemperature, C.kitchenCurrentHeatingCooling,
            C.kitchenTargetTemperature, C.kitchenTargetHeatingCooling,
            C.hallCurrentTemperature, C.hallCurrentHeatingCooling,
            C.hallTargetTemperature, C.hallTargetHeatingCooling,
            // The fans: power state, active and current fan state only.
            C.loungeActive, C.hallFanPower,
          ]
        ),
        ZoneCard(kind: .lights, watchedIDs: [C.kitchenLightPower, C.pantryLightPower]),
      ]
    )
    #expect(garden.cards == [ZoneCard(kind: .valves, watchedIDs: [C.dripValveActive, C.hoseValveActive])])
    #expect(entry.cards == [ZoneCard(kind: .locks, watchedIDs: [C.frontDoorLockState, C.sideGateLockState])])
  }
}
