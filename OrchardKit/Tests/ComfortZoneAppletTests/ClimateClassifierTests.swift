import Dependencies
import Foundation
import HomeKitClient
import Testing

@testable import ComfortZoneApplet

@Suite struct ClimateClassifierTests {
  typealias A = InventedHome.AccessoryID
  typealias R = InventedHome.RoomID
  typealias Z = ClimateTestZones

  func downstairs() throws -> [ClimateAccessory] {
    ClimateClassifier.accessories(in: try InventedHome.zone(InventedHome.ZoneID.downstairs))
  }

  func upstairs() throws -> [ClimateAccessory] {
    ClimateClassifier.accessories(in: try InventedHome.zone(InventedHome.ZoneID.upstairs))
  }

  @Test func aThermostatAndAFanOnOneAccessoryAreAHeatPump() throws {
    let heatPump = try #require(try downstairs().first)

    #expect(heatPump.id == A.loungeHeatPump)
    #expect(heatPump.roomID == R.lounge)
    #expect(heatPump.kind == .heatPump)
    #expect(heatPump.displayName == "Lounge - Lounge Heat Pump")
    #expect(heatPump.thermostat?.id == UUID(1401))
    #expect(heatPump.fan?.id == UUID(1402))
  }

  @Test func aThermostatAndAFanWithOneNameAreOneHeatPump() throws {
    let hall = try downstairs().filter { $0.roomID == R.hall }

    // "Hall Mini Split" and "Hall Mini Split Fan" are one heat pump, by the
    // thermostat's id and the name that both share.
    #expect(hall.count == 1)
    #expect(hall.first?.id == A.hallMiniSplit)
    #expect(hall.first?.kind == .heatPump)
    #expect(hall.first?.displayName == "Hall - Hall Mini Split")
    #expect(hall.first?.thermostat?.id == UUID(1407))
    #expect(hall.first?.fan?.id == UUID(1408))
  }

  @Test func namesThatShareFewerThanThreeCharactersStayApart() throws {
    // "Den Heater" and "De Fan" share "De".
    let accessories = try Z.accessories([
      Z.thermostat(50, "Den Heater", characteristics: [.targetHeatingCooling]),
      Z.fan(51, "De Fan", characteristics: [.powerState]),
    ])
    // In the invented home, "Study Radiator" and "Desk Fan" share nothing.
    let study = try upstairs().filter { $0.roomID == R.study }

    #expect(accessories.map(\.kind) == [.radiator, .fan])
    #expect(study.map(\.id) == [A.studyRadiator, A.deskFan])
    #expect(study.map(\.kind) == [.radiator, .fan])
  }

  @Test func theLongestSharedNameWins() throws {
    let accessories = try Z.accessories([
      Z.thermostat(50, "Office Split", characteristics: [.targetHeatingCooling]),
      Z.fan(51, "Office Fan", characteristics: [.powerState]),
      Z.fan(52, "Office Split Fan", characteristics: [.powerState]),
    ])

    #expect(accessories.map(\.id) == [UUID(50), UUID(51)])
    #expect(accessories.map(\.kind) == [.heatPump, .fan])
    #expect(accessories.first?.displayName == "Annex - Office Split")
    #expect(accessories.first?.fan?.id == UUID(520))
  }

  @Test func aThermostatAloneIsARadiator() throws {
    let kitchen = try downstairs().filter { $0.roomID == R.kitchen }

    #expect(kitchen.count == 1)
    #expect(kitchen.first?.id == A.kitchenRadiator)
    #expect(kitchen.first?.kind == .radiator)
    #expect(kitchen.first?.displayName == "Kitchen - Kitchen Radiator")
    #expect(kitchen.first?.thermostat?.id == UUID(1404))
    #expect(kitchen.first?.fan == nil)
  }

  @Test func aFanAloneStaysAlone() throws {
    let fans = try upstairs().filter { $0.kind == .fan }

    // A ventilation fan counts as a fan.
    #expect(fans.map(\.id) == [A.bedroomFan, A.deskFan])
    #expect(fans.map(\.displayName) == ["Bedroom - Bedroom Fan", "Study - Desk Fan"])
    #expect(fans.map(\.fan?.id) == [UUID(1410), UUID(1413)])
    #expect(fans.allSatisfy { $0.thermostat == nil && $0.fanModeSwitch == nil })
  }

  @Test func aSwitchWithTheHeatPumpsNameIsItsFanModeSwitch() throws {
    let heatPump = try #require(try downstairs().first { $0.id == A.loungeHeatPump })

    // "Lounge Heat Pump Fan Mode" shares "Lounge Heat Pump".
    #expect(heatPump.fanModeSwitch?.id == UUID(1403))
  }

  @Test func aSwitchNamedFanOnlyIsTheFanModeSwitch() throws {
    let heatPump = try #require(try downstairs().first { $0.id == A.hallMiniSplit })

    // "Fan Only Mode" shares no name with the hall's heat pump.
    #expect(heatPump.fanModeSwitch?.id == UUID(1409))
  }

  @Test func aSwitchThatSharesANameWinsOverAKeyword() throws {
    let accessories = try Z.accessories([
      Z.thermostat(50, "Annex Split", characteristics: [.targetHeatingCooling]),
      Z.fan(51, "Annex Split Fan", characteristics: [.powerState]),
      Z.switch(52, "Fan Only"),
      Z.switch(53, "Annex Split Mode"),
    ])

    #expect(accessories.first?.fanModeSwitch?.id == UUID(530))
  }

  @Test func aRadiatorTakesNoSwitch() throws {
    let accessories = try Z.accessories([
      Z.thermostat(50, "Annex Radiator", characteristics: [.targetHeatingCooling]),
      Z.switch(51, "Annex Radiator Fan Mode"),
    ])

    #expect(accessories.map(\.kind) == [.radiator])
    #expect(accessories.first?.fanModeSwitch == nil)
  }

  @Test func eachRoomListsHeatPumpsThenThermostatsAloneThenFans() throws {
    let accessories = try Z.accessories([
      Z.fan(50, "Ceiling Fan", characteristics: [.powerState]),
      Z.thermostat(51, "Radiator", characteristics: [.targetHeatingCooling]),
      Z.thermostat(52, "Boiler", characteristics: [.targetHeatingCooling]),
    ])
    let combined = InventedHome.accessory(
      UUID(53),
      "Wall Unit",
      room: nil,
      services: [
        Z.service(530, .thermostat, [.targetHeatingCooling]),
        Z.service(540, .fan, [.active]),
      ]
    )
    let withCombined = try Z.accessories([
      Z.thermostat(51, "Radiator", characteristics: [.targetHeatingCooling]),
      combined,
    ])

    #expect(accessories.map(\.id) == [UUID(51), UUID(52), UUID(50)])
    #expect(withCombined.map(\.id) == [UUID(53), UUID(51)])
    #expect(try downstairs().map(\.roomID) == [R.lounge, R.kitchen, R.hall])
  }
}
