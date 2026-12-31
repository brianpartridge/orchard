import Foundation
import SQLiteData

/// Saved settings for the climate or the lights of a zone, a row of the
/// `presets` table.
///
/// A row keeps what it was given, also a value that this build does not know,
/// so a preset from a newer build stays as it is. ``content`` says what this
/// build can do with it. Deleting a preset sets `deletedAt`. The row stays, so
/// Recently Deleted can restore it. Nothing deletes a row.
@Table("presets")
struct Preset: Identifiable, Equatable, Sendable {
  let id: UUID
  var name = ""
  var climateMode: ClimateConfiguration?
  /// In °C: the heat pump target for Heat (Both), and otherwise the one target.
  var primaryTemperature: Double?
  /// In °C: the radiator target for Heat (Both).
  var secondaryTemperature: Double?
  var fanSpeed: FanSpeed?
  var oscillates: Bool?
  var lightsMode: LightsMode?
  /// A percent.
  var brightness: Int?
  var createdAt: Date
  var updatedAt: Date
  var deletedAt: Date?
}

/// The settings of a climate preset. Each field that the configuration uses
/// has a value, and the others are `nil`.
struct ClimateSetting: Equatable, Sendable {
  var configuration: ClimateConfiguration
  /// In °C: the heat pump target for Heat (Both), and otherwise the one target.
  var primaryTemperature: Double?
  /// In °C: the radiator target for Heat (Both).
  var secondaryTemperature: Double?
  var fanSpeed: FanSpeed?
  var oscillates: Bool?
}

/// The settings of a lights preset. Only Dim has a brightness.
struct LightsSetting: Equatable, Sendable {
  var mode: LightsMode
  /// A percent, for Dim.
  var brightness: Int?
}

/// What a preset holds, as far as this build knows.
enum PresetContent: Equatable, Sendable {
  case climate(ClimateSetting)
  case lights(LightsSetting)
  /// A value that this build does not know, an empty field that the mode
  /// needs, no mode, or both modes. Nothing applies it.
  case needsNewerVersion
}

extension Preset {
  /// What this preset holds.
  ///
  /// - Climate: `climateMode` is known, the lights fields are empty, and each
  ///   field that the configuration uses has a known value.
  /// - Lights: `lightsMode` is known, the climate fields are empty, and Dim has
  ///   a brightness.
  /// - Needs a newer version: anything else.
  ///
  /// Each value is read again from its text first, so `unknown` with the text
  /// of a known case counts as that case, as `==` does.
  var content: PresetContent {
    let hasClimateFields =
      climateMode != nil || primaryTemperature != nil || secondaryTemperature != nil
      || fanSpeed != nil || oscillates != nil
    let hasLightsFields = lightsMode != nil || brightness != nil
    if let climateMode, !hasLightsFields,
      let setting = climateSetting(ClimateConfiguration(rawValue: climateMode.rawValue))
    {
      return .climate(setting)
    }
    if let lightsMode, !hasClimateFields,
      let setting = lightsSetting(LightsMode(rawValue: lightsMode.rawValue))
    {
      return .lights(setting)
    }
    return .needsNewerVersion
  }

  /// The climate setting with the fields that `configuration` uses, or `nil`
  /// when the configuration or one of those fields is unknown or empty.
  private func climateSetting(_ configuration: ClimateConfiguration) -> ClimateSetting? {
    guard let fields = configuration.fields else { return nil }
    var setting = ClimateSetting(configuration: configuration)
    if fields.contains(.primaryTemperature) {
      guard let primaryTemperature else { return nil }
      setting.primaryTemperature = primaryTemperature
    }
    if fields.contains(.secondaryTemperature) {
      guard let secondaryTemperature else { return nil }
      setting.secondaryTemperature = secondaryTemperature
    }
    if fields.contains(.fan) {
      guard let fanSpeed, let oscillates else { return nil }
      let speed = FanSpeed(rawValue: fanSpeed.rawValue)
      if case .unknown = speed { return nil }
      setting.fanSpeed = speed
      setting.oscillates = oscillates
    }
    return setting
  }

  /// The lights setting of `mode`, or `nil` when the mode is unknown, or Dim
  /// has no brightness.
  private func lightsSetting(_ mode: LightsMode) -> LightsSetting? {
    switch mode {
    case .off, .on: return LightsSetting(mode: mode)
    case .dim:
      guard let brightness else { return nil }
      return LightsSetting(mode: mode, brightness: brightness)
    case .unknown: return nil
    }
  }
}

extension Preset {
  /// The presets that are not deleted, in name order, as Finder sorts names.
  /// The id decides between two with the same name.
  static var listed: SelectOf<Preset> {
    Preset.where { $0.deletedAt.is(nil) }.order { ($0.name.collate(.localizedStandardCompare), $0.id) }
  }

  /// The presets of Recently Deleted: every deleted preset, the newest
  /// deletion first. The id decides between two deleted at the same time.
  static var recentlyDeleted: SelectOf<Preset> {
    Preset.where { $0.deletedAt.isNot(nil) }.order { ($0.deletedAt.desc(), $0.id) }
  }

  /// Adds a climate preset. It keeps only the fields that the configuration uses.
  static func add(id: Preset.ID, name: String, climate: ClimateSetting, now: Date, in db: Database) throws {
    let fields = climate.configuration.fields ?? []
    try Preset.insert {
      Preset(
        id: id,
        name: name,
        climateMode: climate.configuration,
        primaryTemperature: fields.contains(.primaryTemperature) ? climate.primaryTemperature : nil,
        secondaryTemperature: fields.contains(.secondaryTemperature) ? climate.secondaryTemperature : nil,
        fanSpeed: fields.contains(.fan) ? climate.fanSpeed : nil,
        oscillates: fields.contains(.fan) ? climate.oscillates : nil,
        createdAt: now,
        updatedAt: now
      )
    }
    .execute(db)
  }

  /// Adds a lights preset. It keeps the brightness only for Dim.
  static func add(id: Preset.ID, name: String, lights: LightsSetting, now: Date, in db: Database) throws {
    try Preset.insert {
      Preset(
        id: id,
        name: name,
        lightsMode: lights.mode,
        brightness: lights.mode == .dim ? lights.brightness : nil,
        createdAt: now,
        updatedAt: now
      )
    }
    .execute(db)
  }

  /// Gives the preset `id` a new name. It changes only `name` and `updatedAt`,
  /// so a value that this build does not know stays. A deleted preset keeps
  /// its old name.
  static func rename(_ id: Preset.ID, to name: String, now: Date, in db: Database) throws {
    try Preset.where { $0.id.eq(id) && $0.deletedAt.is(nil) }.update {
      $0.name = name
      $0.updatedAt = now
    }
    .execute(db)
  }

  /// Deletes the preset `id` softly: it sets `deletedAt`, and the row stays,
  /// so Recently Deleted can restore it. A deleted preset keeps its first date.
  static func softDelete(_ id: Preset.ID, now: Date, in db: Database) throws {
    try Preset.where { $0.id.eq(id) && $0.deletedAt.is(nil) }.update {
      $0.deletedAt = #bind(now)
      $0.updatedAt = now
    }
    .execute(db)
  }

  /// Puts the deleted preset `id` back, as it was.
  static func restore(_ id: Preset.ID, now: Date, in db: Database) throws {
    try Preset.where { $0.id.eq(id) && $0.deletedAt.isNot(nil) }.update {
      $0.deletedAt = #bind(nil)
      $0.updatedAt = now
    }
    .execute(db)
  }
}

/// Compares names as Finder does, so "Item 2" comes before "Item 10". Every
/// connection gets it (``ComfortZoneDatabase/configuration``).
@DatabaseCollation
nonisolated func localizedStandard(_ lhs: String, _ rhs: String) -> CollationOrder {
  switch lhs.localizedStandardCompare(rhs) {
  case .orderedAscending: .ascending
  case .orderedSame: .same
  case .orderedDescending: .descending
  }
}

extension Collation where Self == NamedCollation {
  /// The collation of ``localizedStandard(_:_:)``.
  static var localizedStandardCompare: Self { Self($localizedStandard) }
}
