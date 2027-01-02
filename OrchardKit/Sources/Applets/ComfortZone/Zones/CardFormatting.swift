import Foundation

/// What a tint on a card or in a sheet means. The dashboard gives each one a
/// color from `DesignSystem`.
enum ZoneTint: Equatable, Sendable {
  case heating
  /// A thermostat set to heat, with nothing heating yet.
  case readyToHeat
  case cooling
  /// A thermostat set to cool, with nothing cooling yet.
  case readyToCool
  case fans
  /// Heat pumps set to heat with electricity.
  case electricHeating
  /// Radiators and heat pumps set to heat together.
  case combinedHeating
  /// Heating and cooling at once, or a jammed lock.
  case warning
  /// Nothing on, open or unlocked.
  case inactive
  case lightOn
  /// Lights set to dim.
  case lightDimmed
  case valveOpen
  case unlocked
  case locked
}

/// The names that a card lists: at most five, in name order, and how many
/// more there are.
struct CardNames: Equatable, Sendable {
  static let limit = 5

  var shown: [String]
  /// How many names are not shown.
  var more: Int

  init(_ names: [String]) {
    let sorted = names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    shown = Array(sorted.prefix(Self.limit))
    more = sorted.count - shown.count
  }

  /// "+<n> more", when names are not shown.
  var moreText: String? {
    guard more > 0 else { return nil }
    return String(
      localized: "+\(more) more",
      bundle: .module,
      comment:
        "Comfort Zone: on a card, after the names that it lists, the number of names that it does not show."
    )
  }
}

enum Temperature {
  /// `celsius` in the measurement system of `locale`, with no decimals, as
  /// a weather report shows it.
  static func text(celsius: Double, locale: Locale) -> String {
    Measurement(value: celsius, unit: UnitTemperature.celsius).formatted(
      .measurement(
        width: .abbreviated,
        usage: .weather,
        numberFormatStyle: .number.precision(.fractionLength(0))
      )
      .locale(locale)
    )
  }
}

extension Array {
  /// The elements in `localizedStandardCompare` order of their names, then
  /// by id, so that two equal names keep one order.
  func sortedByName(_ name: (Element) -> String, id: (Element) -> UUID) -> [Element] {
    sorted {
      switch name($0).localizedStandardCompare(name($1)) {
      case .orderedAscending: true
      case .orderedDescending: false
      case .orderedSame: id($0).uuidString < id($1).uuidString
      }
    }
  }
}
