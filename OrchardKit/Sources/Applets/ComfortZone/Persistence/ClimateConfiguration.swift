import AppletKit
import SQLiteData

/// What a zone's climate accessories do together, as a preset stores it in
/// `climateMode`.
enum ClimateConfiguration: StoredEnum, QueryBindable {
  case allOff
  case fansOnly
  case cool
  case heatOil
  case heatElectric
  case heatBoth
  case unknown(String)

  static let allCases: [ClimateConfiguration] = [
    .allOff, .fansOnly, .cool, .heatOil, .heatElectric, .heatBoth,
  ]
  /// For display only. A preset with an unknown configuration needs a newer
  /// version, and nothing applies it.
  static let fallback: ClimateConfiguration = .allOff

  var rawValue: String {
    switch self {
    case .allOff: "allOff"
    case .fansOnly: "fansOnly"
    case .cool: "cool"
    case .heatOil: "heatOil"
    case .heatElectric: "heatElectric"
    case .heatBoth: "heatBoth"
    case .unknown(let text): text
    }
  }

  /// The settings of a known configuration, or `nil` for one that this build
  /// does not know.
  ///
  /// The value is read again from its text first, so `unknown` with the text
  /// of a known case has that case's fields, as `==` says.
  var fields: Fields? {
    switch ClimateConfiguration(rawValue: rawValue) {
    case .allOff: []
    case .fansOnly: [.fan]
    case .cool, .heatElectric: [.primaryTemperature, .fan]
    case .heatOil: [.primaryTemperature]
    case .heatBoth: [.primaryTemperature, .secondaryTemperature, .fan]
    case .unknown: nil
    }
  }

  /// The fields of a preset that a configuration uses.
  struct Fields: OptionSet, Sendable {
    let rawValue: Int

    /// The one target, or the heat pump target for Heat (Both).
    static let primaryTemperature = Fields(rawValue: 1 << 0)
    /// The radiator target for Heat (Both).
    static let secondaryTemperature = Fields(rawValue: 1 << 1)
    /// The fan speed and the oscillation.
    static let fan = Fields(rawValue: 1 << 2)
  }
}
