import Foundation

extension ClimateAccessory.Kind {
  /// The kind, as Applies to shows it, as the old sheet's `kindLabel`.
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
