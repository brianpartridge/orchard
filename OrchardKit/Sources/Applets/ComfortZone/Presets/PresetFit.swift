import Foundation
import SQLiteData

extension Preset {
  /// The writes that apply the preset to `zone`, room by room, or `nil` when
  /// it does not fit the zone.
  ///
  /// A climate preset fits when its configuration fits the zone's climate
  /// accessories. A lights preset fits when the zone has a light. A preset
  /// that needs a newer version fits no zone. The rules are the old app's
  /// `ConfigurationApplier`.
  func writes(for zone: DashboardZone) -> [RoomWrites]? {
    switch content {
    case .climate(let setting):
      let accessories = ClimateClassifier.accessories(in: zone)
      guard setting.configuration.fits(accessories) else { return nil }
      return ClimatePlan.writes(
        for: setting.configuration,
        settings: ClimateSettings(setting),
        accessories: accessories
      )
    case .lights(let setting):
      let lights = LightsPlan.lights(in: zone)
      guard !lights.isEmpty else { return nil }
      return LightsPlan.writes(for: setting, lights: lights)
    case .needsNewerVersion:
      return nil
    }
  }

  /// Whether the preset fits `zone`, so the zone's presets menu lists it.
  func fits(_ zone: DashboardZone) -> Bool {
    writes(for: zone) != nil
  }

  /// The SF Symbol of the preset: its configuration's or its mode's, as in the old app.
  var symbol: String {
    switch content {
    case .climate(let setting): setting.configuration.symbol
    case .lights(let setting): setting.mode.symbol
    case .needsNewerVersion: "slider.horizontal.3"
    }
  }
}

extension ClimateSettings {
  /// The settings of a climate preset. A field that the configuration does
  /// not use is empty in the preset. It keeps the sheet's default here, and
  /// ``ClimatePlan`` never writes it.
  init(_ setting: ClimateSetting) {
    self.init()
    if let primaryTemperature = setting.primaryTemperature {
      self.primaryTemperature = primaryTemperature
    }
    if let secondaryTemperature = setting.secondaryTemperature {
      self.secondaryTemperature = secondaryTemperature
    }
    if let fanSpeed = setting.fanSpeed {
      self.fanSpeed = fanSpeed
    }
    if let oscillates = setting.oscillates {
      self.oscillates = oscillates
    }
  }
}

extension FetchAll {
  /// A list that stays empty and reads no database, for a dashboard whose
  /// database did not open.
  ///
  /// `FetchAll()` of a table reads every row of `\.defaultDatabase`. Here the
  /// element is any type, so only the initializer that reads nothing applies.
  static var readingNothing: FetchAll {
    FetchAll(wrappedValue: [])
  }
}
