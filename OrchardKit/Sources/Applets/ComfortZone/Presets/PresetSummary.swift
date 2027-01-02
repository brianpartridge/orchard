import Foundation

/// A preset as Manage Presets and Recently Deleted list it: its symbol, its
/// name and its summary, as the old `ConfigurationsManageSheet` showed them.
struct PresetRow: Equatable, Identifiable {
  var id: Preset.ID
  var name: String
  var symbol: String
  /// Such as "Climate: Cool · 72°F · fan auto · oscillate", "Lights: Dim 40%"
  /// or "Needs a newer version".
  var summary: String
}

extension PresetRow {
  init(_ preset: Preset, locale: Locale) {
    id = preset.id
    name = preset.name
    symbol = preset.symbol
    summary = preset.summary(locale: locale)
  }
}

extension Preset {
  /// What the preset holds, in words, with the targets in the unit of
  /// `locale`, as the old `SavedConfiguration.summary` says it.
  func summary(locale: Locale) -> String {
    switch content {
    case .climate(let setting):
      String(
        localized: "Climate: \(setting.summary(locale: locale))",
        bundle: .module,
        comment:
          "Comfort Zone: the summary of a climate preset in Manage Presets. The value is its settings, such as Cool · 72°F · fan auto."
      )
    case .lights(let setting):
      String(
        localized: "Lights: \(setting.summary(locale: locale))",
        bundle: .module,
        comment:
          "Comfort Zone: the summary of a lights preset in Manage Presets. The value is its mode, such as Dim 40%."
      )
    case .needsNewerVersion:
      String(
        localized: "Needs a newer version",
        bundle: .module,
        comment:
          "Comfort Zone: in Manage Presets, the summary of a preset that a newer version of Orchard saved, which this one cannot apply."
      )
    }
  }
}

extension ClimateSetting {
  /// The configuration, then each setting that it uses, joined by " · ", as
  /// the old `ClimateSetting.summary`: "Cool · 72°F · fan auto · oscillate",
  /// or "Heat (Both) · 22°C · radiator 20°C · fan medium".
  func summary(locale: Locale) -> String {
    var parts = [configuration.label]
    if let primaryTemperature {
      parts.append(ClimateTemperature.text(celsius: primaryTemperature, locale: locale))
    }
    if let secondaryTemperature {
      let target = ClimateTemperature.text(celsius: secondaryTemperature, locale: locale)
      parts.append(
        String(
          localized: "radiator \(target)",
          bundle: .module,
          comment:
            "Comfort Zone: in the summary of a Heat (Both) preset, the radiator target. The value is a temperature, such as 20°C."
        )
      )
    }
    if let fanSpeed {
      let speed = fanSpeed.label.lowercased(with: locale)
      parts.append(
        String(
          localized: "fan \(speed)",
          bundle: .module,
          comment:
            "Comfort Zone: in the summary of a climate preset, the fan speed. The value is the speed in lower case, such as auto."
        )
      )
    }
    if oscillates == true {
      parts.append(
        String(
          localized: "oscillate",
          bundle: .module,
          comment: "Comfort Zone: in the summary of a climate preset whose fans oscillate."
        )
      )
    }
    return parts.joined(separator: " · ")
  }
}

extension LightsSetting {
  /// The mode, with the brightness for Dim, as the old `LightsSetting.summary`:
  /// "Dim 40%", "On" or "Off".
  func summary(locale: Locale) -> String {
    guard let brightness else { return mode.label }
    let percent = brightness.formatted(.percent.locale(locale))
    return String(
      localized: "\(mode.label) \(percent)",
      bundle: .module,
      comment:
        "Comfort Zone: in the summary of a lights preset, the mode and its brightness, such as Dim 40%."
    )
  }
}
