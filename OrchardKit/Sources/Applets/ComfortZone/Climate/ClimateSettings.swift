import Foundation

extension ClimateConfiguration {
  var label: String {
    // `resolved` is never `unknown`. It shares the case of the fallback.
    switch resolved {
    case .allOff, .unknown:
      String(
        localized: "All Off",
        bundle: .module,
        comment: "Comfort Zone: the climate configuration that turns every accessory off."
      )
    case .fansOnly:
      String(
        localized: "Fans Only",
        bundle: .module,
        comment: "Comfort Zone: the climate configuration that runs only the fans."
      )
    case .cool:
      String(
        localized: "Cool",
        bundle: .module,
        comment: "Comfort Zone: the climate configuration where heat pumps cool."
      )
    case .heatOil:
      String(
        localized: "Heat (Oil)",
        bundle: .module,
        comment: "Comfort Zone: the climate configuration where radiators heat."
      )
    case .heatElectric:
      String(
        localized: "Heat (Electric)",
        bundle: .module,
        comment: "Comfort Zone: the climate configuration where heat pumps heat."
      )
    case .heatBoth:
      String(
        localized: "Heat (Both)",
        bundle: .module,
        comment: "Comfort Zone: the climate configuration where radiators and heat pumps heat."
      )
    }
  }

  /// The SF Symbol of the configuration.
  var symbol: String {
    switch resolved {
    case .allOff, .unknown: "power"
    case .fansOnly: "fan.fill"
    case .cool: "snowflake"
    case .heatOil: "flame.fill"
    case .heatElectric: "bolt.fill"
    case .heatBoth: "flame.circle.fill"
    }
  }

  var tint: ZoneTint {
    switch resolved {
    case .allOff, .unknown: .inactive
    case .fansOnly: .fans
    case .cool: .cooling
    case .heatOil: .heating
    case .heatElectric: .electricHeating
    case .heatBoth: .combinedHeating
    }
  }

  /// Whether the configuration fits a zone with `accessories`. A
  /// configuration that this build does not know fits nothing.
  func fits(_ accessories: [ClimateAccessory]) -> Bool {
    let hasRadiator = accessories.contains { $0.kind == .radiator }
    let hasHeatPump = accessories.contains { $0.kind == .heatPump }
    let hasFan = hasHeatPump || accessories.contains { $0.kind == .fan }
    switch ClimateConfiguration(rawValue: rawValue) {
    case .allOff: return !accessories.isEmpty
    case .fansOnly: return hasFan
    case .cool, .heatElectric: return hasHeatPump
    case .heatOil: return hasRadiator
    case .heatBoth: return hasRadiator && hasHeatPump
    case .unknown: return false
    }
  }

  /// The fan speeds that the configuration offers. Fans Only offers no Auto,
  /// because Auto follows a demand to heat or cool.
  var fanSpeeds: [FanSpeed] {
    switch ClimateConfiguration(rawValue: rawValue) {
    case .fansOnly: [.low, .medium, .high]
    case .cool, .heatElectric, .heatBoth: FanSpeed.allCases
    case .allOff, .heatOil, .unknown: []
    }
  }

  /// Whether the configuration sets the fan speed and the oscillation.
  var usesFan: Bool {
    fields?.contains(.fan) ?? false
  }

  /// The configuration that the climate sheet opens on: Fans Only when it
  /// fits, else the first that fits, else Fans Only.
  static func opening(for accessories: [ClimateAccessory]) -> ClimateConfiguration {
    if ClimateConfiguration.fansOnly.fits(accessories) { return .fansOnly }
    return allCases.first { $0.fits(accessories) } ?? .fansOnly
  }
}

extension FanSpeed {
  var label: String {
    // `resolved` is never `unknown`. It shares the case of the fallback.
    switch resolved {
    case .auto:
      String(
        localized: "Auto",
        bundle: .module,
        comment: "Comfort Zone: the fan speed where the heat pump chooses the speed."
      )
    case .low:
      String(localized: "Low", bundle: .module, comment: "Comfort Zone: the lowest fan speed.")
    case .medium, .unknown:
      String(localized: "Medium", bundle: .module, comment: "Comfort Zone: the middle fan speed.")
    case .high:
      String(localized: "High", bundle: .module, comment: "Comfort Zone: the highest fan speed.")
    }
  }

  /// The rotation speed that the speed writes, in percent. `nil` for Auto,
  /// which writes no speed and lets the accessory choose, and for a speed
  /// that this build does not know, which ``ClimatePlan`` never writes.
  var rotationSpeedPercent: Double? {
    switch FanSpeed(rawValue: rawValue) {
    case .auto, .unknown: nil
    case .low: 33
    case .medium: 66
    case .high: 100
    }
  }

  /// Whether this build knows the speed.
  var isKnown: Bool {
    if case .unknown = FanSpeed(rawValue: rawValue) { return false }
    return true
  }
}

extension ClimateAccessory.Kind {
  /// The kind, as Applies to shows it.
  var label: String {
    switch self {
    case .radiator:
      String(
        localized: "Radiator",
        bundle: .module,
        comment: "Comfort Zone: in Applies to, a thermostat with no fan."
      )
    case .heatPump:
      String(
        localized: "Heat pump",
        bundle: .module,
        comment: "Comfort Zone: in Applies to, a thermostat and its fan, which heat and cool."
      )
    case .fan:
      String(
        localized: "Fan",
        bundle: .module,
        comment: "Comfort Zone: in Applies to, a fan with no thermostat."
      )
    }
  }

  /// The SF Symbol of the kind, as the old sheet's `kindIcon`.
  var symbol: String {
    switch self {
    case .radiator: "thermometer.medium"
    case .heatPump: "thermometer.and.liquid.waves"
    case .fan: "fan"
    }
  }
}

/// The settings of a climate configuration, as the old
/// `ClimatePresetParams`. Targets are in °C.
struct ClimateSettings: Equatable, Sendable {
  /// The one target, or the heat pump target for Heat (Both).
  var primaryTemperature: Double = 21
  /// The radiator target for Heat (Both).
  var secondaryTemperature: Double = 21
  var fanSpeed: FanSpeed = .medium
  var oscillates = false

  /// The settings that the climate sheet opens with for `configuration`:
  /// 21 °C for both targets, Medium and no oscillation, then the defaults of
  /// `configuration`, as the old sheet set them when it appeared.
  static func opening(
    for configuration: ClimateConfiguration,
    zoneOscillates: Bool,
    locale: Locale
  ) -> ClimateSettings {
    var settings = ClimateSettings()
    settings.applyDefaults(for: configuration, zoneOscillates: zoneOscillates, locale: locale)
    return settings
  }

  /// Sets the defaults of the old app for a choice of `configuration`. Cool
  /// sets the target to 72 °F or 22 °C, in the unit of `locale`. The fan
  /// speed becomes Auto where Auto is offered, else Low. Oscillation turns
  /// on when the configuration uses the fan and the zone has it. Every other
  /// setting stays.
  mutating func applyDefaults(for configuration: ClimateConfiguration, zoneOscillates: Bool, locale: Locale) {
    if configuration == .cool {
      let unit = ClimateTemperature.unit(for: locale)
      primaryTemperature = ClimateTemperature.celsius(fromDisplay: unit == .celsius ? 22 : 72, locale: locale)
    }
    let speeds = configuration.fanSpeeds
    if !speeds.isEmpty {
      fanSpeed = speeds.contains(.auto) ? .auto : .low
    }
    if configuration.usesFan && zoneOscillates {
      oscillates = true
    }
  }
}

/// Targets in the unit of the device, as the old `ClimateTemp` and
/// `TemperatureStepper`.
enum ClimateTemperature {
  /// °C where the measurement system of `locale` is metric, else °F.
  static func unit(for locale: Locale) -> UnitTemperature {
    locale.measurementSystem == .metric ? .celsius : .fahrenheit
  }

  static func display(fromCelsius celsius: Double, locale: Locale) -> Double {
    Measurement(value: celsius, unit: UnitTemperature.celsius).converted(to: unit(for: locale)).value
  }

  static func celsius(fromDisplay value: Double, locale: Locale) -> Double {
    Measurement(value: value, unit: unit(for: locale)).converted(to: .celsius).value
  }

  /// `celsius` in the unit of `locale`, with no decimals, such as "72°F".
  /// It is the unit that ``step(_:by:locale:)`` steps in.
  static func text(celsius: Double, locale: Locale) -> String {
    Measurement(value: display(fromCelsius: celsius, locale: locale), unit: unit(for: locale)).formatted(
      .measurement(
        width: .abbreviated,
        usage: .asProvided,
        numberFormatStyle: .number.precision(.fractionLength(0))
      )
      .locale(locale)
    )
  }

  /// `celsius` moved `degrees` in the unit of `locale`, from the rounded
  /// value in that unit.
  static func step(_ celsius: Double, by degrees: Int, locale: Locale) -> Double {
    let display = display(fromCelsius: celsius, locale: locale).rounded() + Double(degrees)
    return Self.celsius(fromDisplay: display, locale: locale)
  }
}
