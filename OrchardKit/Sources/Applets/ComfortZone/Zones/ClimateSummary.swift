import Foundation
import HomeKitClient

/// What the climate of a zone is doing, as the old `ClimateCellView.mode`.
/// The first case that matches wins.
enum ClimateMode: Equatable, Sendable {
  /// One unit heats while another cools. The zone's row warns.
  case mixed
  case cooling
  case heatingWithFans
  case heating
  case fans
  case readyToHeat
  case readyToCool
  /// Thermostats are set to heat and to cool, and nothing runs.
  case standby
  case idle

  var label: String {
    switch self {
    case .mixed:
      String(
        localized: "Mixed",
        bundle: .module,
        comment: "Comfort Zone: the climate of a zone when one unit heats while another cools."
      )
    case .cooling:
      String(
        localized: "Cooling",
        bundle: .module,
        comment: "Comfort Zone: the climate of a zone, or of an accessory, that cools."
      )
    case .heatingWithFans:
      String(
        localized: "Heating + Fans",
        bundle: .module,
        comment: "Comfort Zone: the climate of a zone that heats while a fan runs."
      )
    case .heating:
      String(
        localized: "Heating",
        bundle: .module,
        comment: "Comfort Zone: the climate of a zone, or of an accessory, that heats."
      )
    case .fans:
      String(
        localized: "Fans",
        bundle: .module,
        comment: "Comfort Zone: the climate of a zone where only fans run."
      )
    case .readyToHeat:
      String(
        localized: "Ready to heat",
        bundle: .module,
        comment: "Comfort Zone: the climate of a zone set to heat, with nothing heating yet."
      )
    case .readyToCool:
      String(
        localized: "Ready to cool",
        bundle: .module,
        comment: "Comfort Zone: the climate of a zone set to cool, with nothing cooling yet."
      )
    case .standby:
      String(
        localized: "Standby",
        bundle: .module,
        comment: "Comfort Zone: the climate of a zone set to heat and to cool, with nothing running."
      )
    case .idle:
      String(
        localized: "Idle",
        bundle: .module,
        comment:
          "Comfort Zone: the climate of a zone where nothing runs and nothing is set, and the sheet section of climate accessories that are off."
      )
    }
  }

  /// The SF Symbol of the card.
  var symbol: String {
    switch self {
    case .mixed: "exclamationmark.triangle.fill"
    case .cooling, .readyToCool: "snowflake"
    case .heatingWithFans, .heating, .readyToHeat: "flame.fill"
    case .fans: "fan.fill"
    case .standby: "thermometer.and.liquid.waves"
    case .idle: "thermometer.medium"
    }
  }

  var tint: ZoneTint {
    switch self {
    case .mixed: .warning
    case .cooling: .cooling
    case .heatingWithFans, .heating: .heating
    case .fans: .fans
    case .readyToHeat: .readyToHeat
    case .readyToCool: .readyToCool
    case .standby, .idle: .inactive
    }
  }
}

/// What the climate card of a zone shows, as the old `ClimateCellView`.
struct ClimateSummary: Equatable, Sendable {
  var thermostatCount: Int
  var fanCount: Int
  /// The fans that run, by ``HomeKitClient/Service/fanIsOn(in:)``.
  var fansOn: Int
  /// The thermostats whose current heating cooling is 1.
  var heatingCount: Int
  /// The thermostats whose current heating cooling is 2.
  var coolingCount: Int
  /// The average current temperature of the thermostats that have one.
  var averageCelsius: Double?
  /// The lowest and highest target temperature of the thermostats that are
  /// not off.
  var targetsCelsius: ClosedRange<Double>?
  var mode: ClimateMode
  /// The accessories with a thermostat that runs or a fan that is on.
  var onNames: CardNames

  init(zone: DashboardZone, values: CharacteristicValues) {
    let thermostats = zone.thermostatServices
    let fans = zone.fanServices
    let currentModes = thermostats.compactMap { $0.characteristic(.currentHeatingCooling)?.int(in: values) }
    let targetModes = thermostats.compactMap { $0.characteristic(.targetHeatingCooling)?.int(in: values) }
    let currentTemperatures = thermostats.compactMap {
      $0.characteristic(.currentTemperature)?.number(in: values)
    }
    let targets = thermostats.compactMap { service -> Double? in
      guard let mode = service.characteristic(.targetHeatingCooling)?.int(in: values), mode != 0 else {
        return nil
      }
      return service.characteristic(.targetTemperature)?.number(in: values)
    }

    thermostatCount = thermostats.count
    fanCount = fans.count
    fansOn = fans.filter { $0.fanIsOn(in: values) == true }.count
    heatingCount = currentModes.filter { $0 == 1 }.count
    coolingCount = currentModes.filter { $0 == 2 }.count
    averageCelsius =
      currentTemperatures.isEmpty ? nil : currentTemperatures.reduce(0, +) / Double(currentTemperatures.count)
    if let low = targets.min(), let high = targets.max() {
      targetsCelsius = low...high
    } else {
      targetsCelsius = nil
    }
    mode = Self.mode(
      heating: heatingCount,
      cooling: coolingCount,
      fansOn: fansOn,
      hasHeatTarget: targetModes.contains { $0 == 1 || $0 == 3 },
      hasCoolTarget: targetModes.contains { $0 == 2 || $0 == 3 }
    )
    onNames = CardNames(
      zone.accessories
        .filter { accessory in
          accessory.services.contains { service in
            if service.kind == .thermostat {
              guard let mode = service.characteristic(.currentHeatingCooling)?.int(in: values) else {
                return false
              }
              return mode != 0
            }
            return service.isFan && service.fanIsOn(in: values) == true
          }
        }
        .map(\.displayName)
    )
  }

  private static func mode(
    heating: Int,
    cooling: Int,
    fansOn: Int,
    hasHeatTarget: Bool,
    hasCoolTarget: Bool
  ) -> ClimateMode {
    if heating > 0 && cooling > 0 { return .mixed }
    if cooling > 0 { return .cooling }
    if heating > 0 { return fansOn > 0 ? .heatingWithFans : .heating }
    if fansOn > 0 { return .fans }
    switch (hasHeatTarget, hasCoolTarget) {
    case (true, true): return .standby
    case (true, false): return .readyToHeat
    case (false, true): return .readyToCool
    case (false, false): return .idle
    }
  }

  /// Whether the zone's row warns: one unit heats while another cools.
  var warnsTheZone: Bool {
    mode == .mixed
  }

  /// The average current temperature, or "—" with none.
  func currentText(locale: Locale) -> String {
    averageCelsius.map { Temperature.text(celsius: $0, locale: locale) } ?? "—"
  }

  /// "target <t>" when the targets are within 1 degree, else "target <low>–<high>".
  /// `nil` when every thermostat is off.
  func targetText(locale: Locale) -> String? {
    guard let targetsCelsius else { return nil }
    let low = Temperature.text(celsius: targetsCelsius.lowerBound, locale: locale)
    let high = Temperature.text(celsius: targetsCelsius.upperBound, locale: locale)
    if targetsCelsius.upperBound - targetsCelsius.lowerBound <= 1 || low == high {
      return String(
        localized: "target \(low)",
        bundle: .module,
        comment: "Comfort Zone: on the climate card, the target temperature of the thermostats that are on."
      )
    }
    return String(
      localized: "target \(low)–\(high)",
      bundle: .module,
      comment:
        "Comfort Zone: on the climate card, the lowest and highest target temperature of the thermostats that are on."
    )
  }

  /// "<n> thermostats · <x>/<n> fans on", each part only when the zone has
  /// that kind.
  var subtitle: String {
    var parts: [String] = []
    if thermostatCount > 0 {
      parts.append(
        String(
          localized: "\(thermostatCount) thermostats",
          bundle: .module,
          comment: "Comfort Zone: on the climate card, the number of thermostats in the zone."
        )
      )
    }
    if fanCount > 0 {
      parts.append(
        String(
          localized: "\(fansOn)/\(fanCount) fans on",
          bundle: .module,
          comment:
            "Comfort Zone: on the climate card, the number of fans that run, and the number of fans in the zone."
        )
      )
    }
    return parts.joined(separator: " · ")
  }

  /// "<h> heating · <c> cooling", when one unit heats while another cools.
  var warning: String? {
    guard mode == .mixed else { return nil }
    return String(
      localized: "\(heatingCount) heating · \(coolingCount) cooling",
      bundle: .module,
      comment:
        "Comfort Zone: the warning on the climate card when units heat and cool at once. The first value is the number that heat, the second the number that cool."
    )
  }
}

extension DashboardZone {
  /// Whether the zone's row warns, because its climate mode is Mixed.
  func showsWarning(values: CharacteristicValues) -> Bool {
    cards.contains { $0.kind == .climate } && ClimateSummary(zone: self, values: values).warnsTheZone
  }
}
