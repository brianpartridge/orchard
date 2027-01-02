import Dependencies
import Foundation
import HomeKitClient
import Testing

@testable import ComfortZoneApplet

@Suite struct ClimateConfigurationTests {
  typealias Z = ClimateTestZones

  /// A locale whose measurement system is US, so targets are in °F.
  let fahrenheit = Locale(identifier: "en_US")
  /// A locale whose measurement system is metric, so targets are in °C.
  let celsius = Locale(identifier: "de_DE")

  /// Heat pumps and a radiator.
  func downstairs() throws -> [ClimateAccessory] {
    ClimateClassifier.accessories(in: try InventedHome.zone(InventedHome.ZoneID.downstairs))
  }

  /// Two fans alone and a radiator.
  func upstairs() throws -> [ClimateAccessory] {
    ClimateClassifier.accessories(in: try InventedHome.zone(InventedHome.ZoneID.upstairs))
  }

  func radiatorOnly() throws -> [ClimateAccessory] {
    try Z.accessories([Z.thermostat(50, "Radiator", characteristics: [.targetHeatingCooling])])
  }

  func fanOnly() throws -> [ClimateAccessory] {
    try Z.accessories([Z.fan(50, "Ceiling Fan", characteristics: [.powerState])])
  }

  @Test func allOffFitsAnyClimateAccessory() throws {
    #expect(ClimateConfiguration.allOff.fits(try downstairs()))
    #expect(ClimateConfiguration.allOff.fits(try upstairs()))
    #expect(ClimateConfiguration.allOff.fits(try radiatorOnly()))
    #expect(ClimateConfiguration.allOff.fits(try fanOnly()))
    #expect(!ClimateConfiguration.allOff.fits([]))
  }

  @Test func fansOnlyNeedsAFan() throws {
    // A heat pump's fan counts.
    #expect(ClimateConfiguration.fansOnly.fits(try downstairs()))
    #expect(ClimateConfiguration.fansOnly.fits(try upstairs()))
    #expect(ClimateConfiguration.fansOnly.fits(try fanOnly()))
    #expect(!ClimateConfiguration.fansOnly.fits(try radiatorOnly()))
  }

  @Test func coolAndHeatElectricNeedAHeatPump() throws {
    for configuration in [ClimateConfiguration.cool, .heatElectric] {
      #expect(configuration.fits(try downstairs()))
      #expect(!configuration.fits(try upstairs()))
      #expect(!configuration.fits(try fanOnly()))
    }
  }

  @Test func heatOilNeedsARadiator() throws {
    #expect(ClimateConfiguration.heatOil.fits(try downstairs()))
    #expect(ClimateConfiguration.heatOil.fits(try upstairs()))
    #expect(!ClimateConfiguration.heatOil.fits(try fanOnly()))
  }

  @Test func heatBothNeedsBoth() throws {
    #expect(ClimateConfiguration.heatBoth.fits(try downstairs()))
    #expect(!ClimateConfiguration.heatBoth.fits(try upstairs()))
    #expect(!ClimateConfiguration.heatBoth.fits(try radiatorOnly()))
  }

  @Test func anUnknownConfigurationFitsNothing() throws {
    #expect(!ClimateConfiguration.unknown("dehumidify").fits(try downstairs()))
    #expect(ClimateConfiguration.unknown("dehumidify").fanSpeeds.isEmpty)
    #expect(ClimateConfiguration.unknown("cool").fits(try downstairs()))
  }

  @Test func fansOnlyOffersNoAuto() {
    #expect(ClimateConfiguration.fansOnly.fanSpeeds == [.low, .medium, .high])
    #expect(ClimateConfiguration.cool.fanSpeeds == [.auto, .low, .medium, .high])
    #expect(ClimateConfiguration.heatElectric.fanSpeeds == [.auto, .low, .medium, .high])
    #expect(ClimateConfiguration.heatBoth.fanSpeeds == [.auto, .low, .medium, .high])
    #expect(ClimateConfiguration.heatOil.fanSpeeds.isEmpty)
    #expect(ClimateConfiguration.allOff.fanSpeeds.isEmpty)
  }

  @Test func eachFanSpeedHasItsPercent() {
    #expect(FanSpeed.auto.rotationSpeedPercent == nil)
    #expect(FanSpeed.low.rotationSpeedPercent == 33)
    #expect(FanSpeed.medium.rotationSpeedPercent == 66)
    #expect(FanSpeed.high.rotationSpeedPercent == 100)
  }

  @Test func oscillationNeedsASwingMode() throws {
    // The lounge heat pump and the bedroom fan have a swing mode.
    #expect(ClimateClassifier.oscillates(try downstairs()))
    #expect(ClimateClassifier.oscillates(try upstairs()))
    #expect(!ClimateClassifier.oscillates(try fanOnly()))
    #expect(!ClimateClassifier.oscillates(try radiatorOnly()))
  }

  @Test func theSheetOpensOnFansOnly() throws {
    let configuration = ClimateConfiguration.opening(for: try downstairs())
    let settings = ClimateSettings.opening(for: configuration, zoneOscillates: true, locale: celsius)
    let withoutSwing = ClimateSettings.opening(for: configuration, zoneOscillates: false, locale: celsius)

    // 21 °C for both targets, then the defaults of Fans Only, as the old
    // sheet set them when it appeared.
    #expect(configuration == .fansOnly)
    #expect(
      settings
        == ClimateSettings(primaryTemperature: 21, secondaryTemperature: 21, fanSpeed: .low, oscillates: true)
    )
    #expect(withoutSwing.fanSpeed == .low)
    #expect(!withoutSwing.oscillates)
  }

  @Test func theSheetOpensOnTheFirstThatFits() throws {
    let configuration = ClimateConfiguration.opening(for: try radiatorOnly())
    let settings = ClimateSettings.opening(for: configuration, zoneOscillates: false, locale: celsius)

    #expect(configuration == .allOff)
    #expect(settings == ClimateSettings(primaryTemperature: 21, secondaryTemperature: 21, fanSpeed: .medium))
  }

  @Test func coolStartsAt72InFahrenheit() {
    var settings = ClimateSettings()
    settings.applyDefaults(for: .cool, zoneOscillates: false, locale: fahrenheit)

    #expect(abs(settings.primaryTemperature - (72 - 32) * 5 / 9) < 1e-9)
    #expect(settings.secondaryTemperature == 21)
  }

  @Test func coolStartsAt22InCelsius() {
    var settings = ClimateSettings()
    settings.applyDefaults(for: .cool, zoneOscillates: false, locale: celsius)

    #expect(abs(settings.primaryTemperature - 22) < 1e-9)
  }

  @Test func otherConfigurationsKeepTheTargets() {
    for configuration in [ClimateConfiguration.heatOil, .heatElectric, .heatBoth] {
      var settings = ClimateSettings(primaryTemperature: 19, secondaryTemperature: 18)
      settings.applyDefaults(for: configuration, zoneOscillates: false, locale: celsius)

      #expect(settings.primaryTemperature == 19)
      #expect(settings.secondaryTemperature == 18)
    }
  }

  @Test func theFanStartsOnAutoWhereItIsOffered() {
    for configuration in [ClimateConfiguration.cool, .heatElectric, .heatBoth] {
      var settings = ClimateSettings(fanSpeed: .high)
      settings.applyDefaults(for: configuration, zoneOscillates: false, locale: celsius)

      #expect(settings.fanSpeed == .auto)
    }
  }

  @Test func theFanStartsLowWithoutAuto() {
    var fansOnly = ClimateSettings(fanSpeed: .high)
    fansOnly.applyDefaults(for: .fansOnly, zoneOscillates: false, locale: celsius)
    // A configuration with no fan keeps the speed.
    var heatOil = ClimateSettings(fanSpeed: .high)
    heatOil.applyDefaults(for: .heatOil, zoneOscillates: false, locale: celsius)

    #expect(fansOnly.fanSpeed == .low)
    #expect(heatOil.fanSpeed == .high)
  }

  @Test func oscillationStartsOnWhereTheZoneHasIt() {
    for configuration in [ClimateConfiguration.fansOnly, .cool, .heatElectric, .heatBoth] {
      var withSwing = ClimateSettings()
      withSwing.applyDefaults(for: configuration, zoneOscillates: true, locale: celsius)
      var withoutSwing = ClimateSettings()
      withoutSwing.applyDefaults(for: configuration, zoneOscillates: false, locale: celsius)

      #expect(withSwing.oscillates)
      #expect(!withoutSwing.oscillates)
    }
    // A configuration with no fan turns nothing on, and turns nothing off.
    var heatOil = ClimateSettings()
    heatOil.applyDefaults(for: .heatOil, zoneOscillates: true, locale: celsius)
    var stays = ClimateSettings(oscillates: true)
    stays.applyDefaults(for: .cool, zoneOscillates: false, locale: celsius)

    #expect(!heatOil.oscillates)
    #expect(stays.oscillates)
  }

  @Test func aStepIsOneDegreeInTheDevicesUnit() {
    // 21 °C is 69.8 °F, which rounds to 70 °F.
    let up = ClimateTemperature.step(21, by: 1, locale: fahrenheit)
    let down = ClimateTemperature.step(21, by: -1, locale: fahrenheit)
    // 21.4 °C rounds to 21 °C.
    let metricUp = ClimateTemperature.step(21.4, by: 1, locale: celsius)
    let metricDown = ClimateTemperature.step(21.4, by: -1, locale: celsius)

    #expect(abs(up - (71 - 32) * 5 / 9) < 1e-9)
    #expect(abs(down - (69 - 32) * 5 / 9) < 1e-9)
    #expect(abs(metricUp - 22) < 1e-9)
    #expect(abs(metricDown - 20) < 1e-9)
  }

  @Test func theOldLabelsSymbolsAndTints() {
    #expect(
      ClimateConfiguration.allCases.map(\.label) == [
        "All Off", "Fans Only", "Cool", "Heat (Oil)", "Heat (Electric)", "Heat (Both)",
      ]
    )
    #expect(
      ClimateConfiguration.allCases.map(\.symbol) == [
        "power", "fan.fill", "snowflake", "flame.fill", "bolt.fill", "flame.circle.fill",
      ]
    )
    #expect(
      ClimateConfiguration.allCases.map(\.tint) == [
        .inactive, .fans, .cooling, .heating, .electricHeating, .combinedHeating,
      ]
    )
    #expect(FanSpeed.allCases.map(\.label) == ["Auto", "Low", "Medium", "High"])
  }
}
