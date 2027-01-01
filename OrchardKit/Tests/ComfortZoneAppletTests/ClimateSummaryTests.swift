import Dependencies
import Foundation
import HomeKitClient
import Testing

@testable import ComfortZoneApplet

@Suite struct ClimateSummaryTests {
  typealias C = InventedHome.CharacteristicID

  /// A locale whose weather is in °C, as in the tests that are not about the unit.
  let celsius = Locale(identifier: "en_GB")

  @Test func averagesTheCurrentTemperatures() throws {
    // Downstairs: 20, 18 and 19 °C.
    let summary = ClimateSummary(zone: try InventedHome.zone(InventedHome.ZoneID.downstairs), values: [:])

    #expect(summary.averageCelsius == 19)
    #expect(summary.currentText(locale: celsius) == "19°C")
  }

  @Test func targetsWithinOneDegreeShowOneValue() throws {
    let summary = ClimateSummary(
      zone: try InventedHome.zone(InventedHome.ZoneID.downstairs),
      values: [
        C.loungeTargetHeatingCooling: InventedHome.value(1),
        C.loungeTargetTemperature: InventedHome.value(21),
        C.kitchenTargetHeatingCooling: InventedHome.value(1),
        C.kitchenTargetTemperature: InventedHome.value(20),
      ]
    )

    #expect(summary.targetText(locale: celsius) == "target 20°C")
  }

  @Test func targetsFurtherApartShowARange() throws {
    let summary = ClimateSummary(
      zone: try InventedHome.zone(InventedHome.ZoneID.downstairs),
      values: [
        C.kitchenTargetHeatingCooling: InventedHome.value(1),
        C.hallTargetHeatingCooling: InventedHome.value(2),
      ]
    )

    #expect(summary.targetText(locale: celsius) == "target 20°C–22°C")
  }

  @Test func aThermostatThatIsOffHasNoTarget() throws {
    // The hall is off, with a target of 22 °C.
    let summary = ClimateSummary(
      zone: try InventedHome.zone(InventedHome.ZoneID.downstairs),
      values: [C.kitchenTargetHeatingCooling: InventedHome.value(1)]
    )
    let allOff = ClimateSummary(zone: try InventedHome.zone(InventedHome.ZoneID.downstairs), values: [:])

    #expect(summary.targetText(locale: celsius) == "target 20°C")
    #expect(allOff.targetText(locale: celsius) == nil)
  }

  @Test func heatingAndCoolingIsMixed() throws {
    let summary = ClimateSummary(
      zone: try InventedHome.zone(InventedHome.ZoneID.downstairs),
      values: [
        C.loungeCurrentHeatingCooling: InventedHome.value(1),
        C.hallCurrentHeatingCooling: InventedHome.value(2),
      ]
    )

    #expect(summary.mode == .mixed)
    #expect(summary.mode.label == "Mixed")
    #expect(summary.mode.symbol == "exclamationmark.triangle.fill")
    #expect(summary.mode.tint == .warning)
    #expect(summary.warning == "1 heating · 1 cooling")
  }

  @Test func heatingWithAFanIsHeatingAndFans() throws {
    let summary = ClimateSummary(
      zone: try InventedHome.zone(InventedHome.ZoneID.downstairs),
      values: [
        C.kitchenCurrentHeatingCooling: InventedHome.value(1),
        C.hallFanPower: InventedHome.value(1),
      ]
    )

    #expect(summary.mode == .heatingWithFans)
    #expect(summary.mode.label == "Heating + Fans")
    #expect(summary.warning == nil)
  }

  @Test func aHeatTargetWithNothingRunningIsReadyToHeat() throws {
    let summary = ClimateSummary(
      zone: try InventedHome.zone(InventedHome.ZoneID.upstairs),
      values: [C.studyTargetHeatingCooling: InventedHome.value(1)]
    )

    #expect(summary.mode == .readyToHeat)
    #expect(summary.mode.tint == .readyToHeat)
  }

  @Test func nothingRunningIsIdle() throws {
    let summary = ClimateSummary(zone: try InventedHome.zone(InventedHome.ZoneID.upstairs), values: [:])

    #expect(summary.mode == .idle)
    #expect(summary.mode.symbol == "thermometer.medium")
    #expect(summary.onNames == CardNames([]))
    #expect(summary.subtitle == "1 thermostat · 0/2 fans on")
  }

  @Test func mixedWarnsTheZone() throws {
    let downstairs = try InventedHome.zone(InventedHome.ZoneID.downstairs)
    let mixed: CharacteristicValues = [
      C.kitchenCurrentHeatingCooling: InventedHome.value(1),
      C.hallCurrentHeatingCooling: InventedHome.value(2),
    ]
    let heating: CharacteristicValues = [C.kitchenCurrentHeatingCooling: InventedHome.value(1)]

    #expect(downstairs.showsWarning(values: mixed))
    #expect(!downstairs.showsWarning(values: heating))
  }

  @Test func aFanIsOnByItsCurrentState() throws {
    let fan = InventedHome.accessory(
      UUID(9101),
      "Attic Fan",
      room: UUID(9201),
      services: [
        InventedHome.service(9301, .fan, [InventedHome.characteristic(UUID(9401), .currentFanState, 2)])
      ]
    )
    let home = Home(
      id: UUID(9001),
      name: "Willow House",
      isPrimary: true,
      currentUserName: nil,
      rooms: [Room(id: UUID(9201), name: "Loft", accessoryIDs: [fan.id])],
      zones: [Zone(id: UUID(9501), name: "Attic", roomIDs: [UUID(9201)])],
      accessories: [fan]
    )
    let attic = try #require(DashboardZones.zones(in: home).first)

    let summary = ClimateSummary(zone: attic, values: [:])

    #expect(summary.fansOn == 1)
    #expect(summary.mode == .fans)
    #expect(summary.onNames.shown == ["Loft - Attic Fan"])
  }

  @Test func listsFiveAndCountsTheRest() throws {
    let downstairs = try InventedHome.zone(InventedHome.ZoneID.downstairs)
    var upstairs = try InventedHome.zone(InventedHome.ZoneID.upstairs)
    // Seven climate accessories: Downstairs' four, then Upstairs' three.
    upstairs.rooms = downstairs.rooms + upstairs.rooms
    let values: CharacteristicValues = [
      C.loungeCurrentHeatingCooling: InventedHome.value(1),
      C.kitchenCurrentHeatingCooling: InventedHome.value(1),
      C.hallCurrentHeatingCooling: InventedHome.value(1),
      C.hallFanPower: InventedHome.value(1),
      C.bedroomFanPower: InventedHome.value(1),
      C.studyCurrentHeatingCooling: InventedHome.value(1),
      C.deskFanActive: InventedHome.value(1),
    ]

    let summary = ClimateSummary(zone: upstairs, values: values)

    #expect(
      summary.onNames.shown == [
        "Bedroom - Bedroom Fan",
        "Hall - Hall Mini Split",
        "Hall - Hall Mini Split Fan",
        "Kitchen - Kitchen Radiator",
        "Lounge - Lounge Heat Pump",
      ]
    )
    #expect(summary.onNames.more == 2)
    #expect(summary.onNames.moreText == "+2 more")
  }

  @Test func showsFahrenheitInTheUnitedStates() throws {
    // Upstairs: 17 °C, set to heat to 19 °C.
    let summary = ClimateSummary(
      zone: try InventedHome.zone(InventedHome.ZoneID.upstairs),
      values: [C.studyTargetHeatingCooling: InventedHome.value(1)]
    )
    let unitedStates = Locale(identifier: "en_US")

    #expect(summary.currentText(locale: unitedStates) == "63°F")
    #expect(summary.targetText(locale: unitedStates) == "target 66°F")
  }

  @Test func showsCelsiusInFrance() throws {
    let summary = ClimateSummary(
      zone: try InventedHome.zone(InventedHome.ZoneID.upstairs),
      values: [C.studyTargetHeatingCooling: InventedHome.value(1)]
    )
    let france = Locale(identifier: "fr_FR")

    #expect(summary.currentText(locale: france).contains("17"))
    #expect(summary.currentText(locale: france).hasSuffix("°C"))
    #expect(summary.targetText(locale: france)?.contains("19") == true)
  }
}
