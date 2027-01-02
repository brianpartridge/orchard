import Foundation

extension LightsMode {
  var label: String {
    // `resolved` is never `unknown`. It shares the case of the fallback.
    switch resolved {
    case .off:
      String(
        localized: "Off",
        bundle: .module,
        comment: "Comfort Zone: the lights mode that turns every light off."
      )
    case .on, .unknown:
      String(
        localized: "On",
        bundle: .module,
        comment: "Comfort Zone: the lights mode that turns every light on, at full brightness."
      )
    case .dim:
      String(
        localized: "Dim",
        bundle: .module,
        comment: "Comfort Zone: the lights mode that turns every light on, at one brightness."
      )
    }
  }

  /// The SF Symbol of the mode.
  var symbol: String {
    switch resolved {
    case .off: "lightbulb.slash"
    case .on, .unknown: "lightbulb.fill"
    case .dim: "lightbulb.max"
    }
  }

  var tint: ZoneTint {
    switch resolved {
    case .off: .inactive
    case .on, .unknown: .lightOn
    case .dim: .lightDimmed
    }
  }
}
