import Foundation

/// What a card of a zone shows, from the zone and its values.
enum CardSummary: Equatable, Sendable {
  case climate(ClimateSummary)
  case lights(LightsSummary)
  case valves(ValvesSummary)
  case locks(LocksSummary)

  init(_ kind: CardKind, zone: DashboardZone, values: CharacteristicValues) {
    switch kind {
    case .climate: self = .climate(ClimateSummary(zone: zone, values: values))
    case .lights: self = .lights(LightsSummary(zone: zone, values: values))
    case .valves: self = .valves(ValvesSummary(zone: zone, values: values))
    case .locks: self = .locks(LocksSummary(zone: zone, values: values))
    }
  }

  var kind: CardKind {
    switch self {
    case .climate: .climate
    case .lights: .lights
    case .valves: .valves
    case .locks: .locks
    }
  }

  /// The SF Symbol of the card, and of its icon when the zone is collapsed.
  var symbol: String {
    switch self {
    case .climate(let summary): summary.mode.symbol
    case .lights(let summary): summary.symbol
    case .valves(let summary): summary.symbol
    case .locks(let summary): summary.symbol
    }
  }

  var tint: ZoneTint {
    switch self {
    case .climate(let summary): summary.mode.tint
    case .lights(let summary): summary.tint
    case .valves(let summary): summary.tint
    case .locks(let summary): summary.tint
    }
  }

  /// The lines of the full card, top to bottom.
  func lines(locale: Locale) -> CardLines {
    switch self {
    case .climate(let summary):
      CardLines(
        value: summary.currentText(locale: locale),
        valueIsActive: true,
        caption: summary.targetText(locale: locale),
        state: summary.mode.label,
        detail: summary.subtitle.isEmpty ? nil : summary.subtitle,
        names: summary.onNames,
        warning: summary.warning
      )
    case .lights(let summary):
      CardLines(
        value: summary.onCount.formatted(.number.locale(locale)),
        valueIsActive: summary.onCount > 0,
        caption: summary.caption,
        names: summary.onNames
      )
    case .valves(let summary):
      CardLines(
        value: summary.openCount.formatted(.number.locale(locale)),
        valueIsActive: summary.openCount > 0,
        caption: summary.caption,
        names: summary.openNames
      )
    case .locks(let summary):
      CardLines(
        value: summary.unlockedCount.formatted(.number.locale(locale)),
        valueIsActive: summary.unlockedCount > 0,
        caption: summary.caption,
        names: summary.unlockedNames,
        warning: summary.warning
      )
    }
  }

  /// What VoiceOver reads for the card and its icon, such as "Lights, 2 of 5 on".
  func accessibilityLabel(locale: Locale) -> String {
    switch self {
    case .climate(let summary):
      let parts = [
        summary.currentText(locale: locale), summary.targetText(locale: locale), summary.mode.label,
      ]
      return String(
        localized: "Climate, \(parts.compactMap(\.self).joined(separator: ", "))",
        bundle: .module,
        comment:
          "Comfort Zone: what VoiceOver reads for the climate card of a zone. The value is the temperature, the target and the state, such as “20°C, target 21°C, Heating”."
      )
    case .lights(let summary):
      return String(
        localized: "Lights, \(summary.onCount) of \(summary.total) on",
        bundle: .module,
        comment:
          "Comfort Zone: what VoiceOver reads for the lights card of a zone. The values are the number of lights that are on, and the number of lights."
      )
    case .valves(let summary):
      return String(
        localized: "Valves, \(summary.openCount) of \(summary.total) open",
        bundle: .module,
        comment:
          "Comfort Zone: what VoiceOver reads for the valves card of a zone. The values are the number of valves that are open, and the number of valves."
      )
    case .locks(let summary):
      let state =
        summary.unlockedCount > 0
        ? String(
          localized: "Locks, \(summary.unlockedCount) of \(summary.total) unlocked",
          bundle: .module,
          comment:
            "Comfort Zone: what VoiceOver reads for the locks card of a zone. The values are the number of locks that are unlocked, and the number of locks."
        )
        : String(
          localized: "Locks, all locked",
          bundle: .module,
          comment: "Comfort Zone: what VoiceOver reads for the locks card of a zone when no lock is unlocked."
        )
      return [state, summary.warning].compactMap(\.self).joined(separator: ", ")
    }
  }
}

/// The text of a full card, as the old `DashboardCard` showed it.
struct CardLines: Equatable, Sendable {
  /// The large value: a temperature or a count.
  var value: String
  /// Whether the value shows in the primary color: something is on, open or
  /// unlocked, or it is a temperature.
  var valueIsActive: Bool
  /// The line under the value, such as "of 5 on" or "target 21°C".
  var caption: String?
  /// The climate's state, such as "Heating", in the card's tint.
  var state: String? = nil
  /// "<n> thermostats · <x>/<n> fans on".
  var detail: String? = nil
  var names: CardNames
  var warning: String? = nil
}
