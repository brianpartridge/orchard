import Dependencies
import Foundation
import SQLiteData
import Testing

@testable import ComfortZoneApplet

@Suite struct PresetTests {
  let created = Date(timeIntervalSince1970: 1_796_000_000)
  let now = Date(timeIntervalSince1970: 1_796_100_000)

  func preset(
    _ id: Int,
    _ name: String = "Preset",
    climateMode: ClimateConfiguration? = nil,
    primaryTemperature: Double? = nil,
    secondaryTemperature: Double? = nil,
    fanSpeed: FanSpeed? = nil,
    oscillates: Bool? = nil,
    lightsMode: LightsMode? = nil,
    brightness: Int? = nil,
    deletedAt: Date? = nil
  ) -> Preset {
    Preset(
      id: UUID(id),
      name: name,
      climateMode: climateMode,
      primaryTemperature: primaryTemperature,
      secondaryTemperature: secondaryTemperature,
      fanSpeed: fanSpeed,
      oscillates: oscillates,
      lightsMode: lightsMode,
      brightness: brightness,
      createdAt: created,
      updatedAt: created,
      deletedAt: deletedAt
    )
  }

  func database(with presets: [Preset]) throws -> DatabaseQueue {
    let database = try migratedDatabase()
    try database.write { db in
      try Preset.insert { presets }.execute(db)
    }
    return database
  }

  // MARK: - What a preset holds

  @Test func aClimatePresetHasItsSettings() {
    #expect(preset(1, climateMode: .allOff).content == .climate(ClimateSetting(configuration: .allOff)))
    #expect(
      preset(2, climateMode: .fansOnly, fanSpeed: .low, oscillates: true).content
        == .climate(ClimateSetting(configuration: .fansOnly, fanSpeed: .low, oscillates: true))
    )
    #expect(
      preset(3, climateMode: .cool, primaryTemperature: 22, fanSpeed: .auto, oscillates: false).content
        == .climate(
          ClimateSetting(configuration: .cool, primaryTemperature: 22, fanSpeed: .auto, oscillates: false)
        )
    )
    #expect(
      preset(4, climateMode: .heatOil, primaryTemperature: 20).content
        == .climate(ClimateSetting(configuration: .heatOil, primaryTemperature: 20))
    )
    #expect(
      preset(5, climateMode: .heatElectric, primaryTemperature: 21, fanSpeed: .high, oscillates: true)
        .content
        == .climate(
          ClimateSetting(
            configuration: .heatElectric,
            primaryTemperature: 21,
            fanSpeed: .high,
            oscillates: true
          )
        )
    )
    #expect(
      preset(
        6,
        climateMode: .heatBoth,
        primaryTemperature: 21.5,
        secondaryTemperature: 19,
        fanSpeed: .medium,
        oscillates: false
      )
      .content
        == .climate(
          ClimateSetting(
            configuration: .heatBoth,
            primaryTemperature: 21.5,
            secondaryTemperature: 19,
            fanSpeed: .medium,
            oscillates: false
          )
        )
    )
  }

  @Test func aLightsPresetHasItsMode() {
    #expect(preset(1, lightsMode: .off).content == .lights(LightsSetting(mode: .off)))
    #expect(preset(2, lightsMode: .on).content == .lights(LightsSetting(mode: .on)))
    #expect(
      preset(3, lightsMode: .dim, brightness: 40).content
        == .lights(LightsSetting(mode: .dim, brightness: 40))
    )
  }

  @Test func anUnknownModeNeedsANewerVersion() {
    #expect(
      preset(1, climateMode: .unknown("boost"), primaryTemperature: 24, fanSpeed: .high, oscillates: true)
        .content == .needsNewerVersion
    )
    #expect(preset(2, lightsMode: .unknown("party")).content == .needsNewerVersion)
  }

  @Test func anUnknownWithTheTextOfAKnownCaseIsThatCase() {
    let climate = preset(
      1,
      climateMode: .unknown("cool"),
      primaryTemperature: 22,
      fanSpeed: .unknown("low"),
      oscillates: true
    )

    #expect(
      climate.content
        == .climate(
          ClimateSetting(configuration: .cool, primaryTemperature: 22, fanSpeed: .low, oscillates: true)
        )
    )
    #expect(
      preset(2, lightsMode: .unknown("dim"), brightness: 40).content
        == .lights(LightsSetting(mode: .dim, brightness: 40))
    )
  }

  @Test func anUnknownFanSpeedNeedsANewerVersion() {
    let content = preset(
      1,
      climateMode: .fansOnly,
      fanSpeed: FanSpeed(rawValue: "turbo"),
      oscillates: false
    )
    .content

    #expect(content == .needsNewerVersion)
  }

  @Test func anEmptyFieldThatTheModeNeedsNeedsANewerVersion() {
    #expect(preset(1, climateMode: .fansOnly, oscillates: true).content == .needsNewerVersion)
    #expect(preset(2, climateMode: .fansOnly, fanSpeed: .low).content == .needsNewerVersion)
    #expect(preset(3, climateMode: .cool, fanSpeed: .auto, oscillates: false).content == .needsNewerVersion)
    #expect(preset(4, climateMode: .heatOil).content == .needsNewerVersion)
    #expect(
      preset(5, climateMode: .heatBoth, primaryTemperature: 21, fanSpeed: .low, oscillates: false).content
        == .needsNewerVersion
    )
    #expect(preset(6, lightsMode: .dim).content == .needsNewerVersion)
  }

  @Test func noModeNeedsANewerVersion() {
    #expect(preset(1).content == .needsNewerVersion)
    #expect(preset(2, primaryTemperature: 21, fanSpeed: .low, oscillates: true).content == .needsNewerVersion)
    #expect(preset(3, brightness: 40).content == .needsNewerVersion)
  }

  @Test func bothModesNeedANewerVersion() {
    #expect(preset(1, climateMode: .allOff, lightsMode: .off).content == .needsNewerVersion)
    #expect(
      preset(2, climateMode: .heatOil, primaryTemperature: 20, brightness: 40).content == .needsNewerVersion
    )
    #expect(preset(3, oscillates: true, lightsMode: .on).content == .needsNewerVersion)
  }

  // MARK: - Queries

  @Test func addKeepsOnlyTheFieldsThatTheModeUses() throws {
    let database = try migratedDatabase()

    try database.write { db in
      try Preset.add(
        id: UUID(1),
        name: "Warm",
        climate: ClimateSetting(
          configuration: .heatOil,
          primaryTemperature: 20,
          secondaryTemperature: 18,
          fanSpeed: .high,
          oscillates: true
        ),
        now: now,
        in: db
      )
      try Preset.add(
        id: UUID(2),
        name: "Bright",
        lights: LightsSetting(mode: .on, brightness: 30),
        now: now,
        in: db
      )
      try Preset.add(
        id: UUID(3),
        name: "Dim",
        lights: LightsSetting(mode: .dim, brightness: 30),
        now: now,
        in: db
      )
      try Preset.add(
        id: UUID(4),
        name: "Chill",
        climate: ClimateSetting(
          configuration: .unknown("cool"),
          primaryTemperature: 21,
          secondaryTemperature: 18,
          fanSpeed: .low,
          oscillates: false
        ),
        now: now,
        in: db
      )
    }

    let rows = try database.read { try Preset.order(by: \.id).fetchAll($0) }
    #expect(
      rows == [
        Preset(
          id: UUID(1),
          name: "Warm",
          climateMode: .heatOil,
          primaryTemperature: 20,
          createdAt: now,
          updatedAt: now
        ),
        Preset(id: UUID(2), name: "Bright", lightsMode: .on, createdAt: now, updatedAt: now),
        Preset(id: UUID(3), name: "Dim", lightsMode: .dim, brightness: 30, createdAt: now, updatedAt: now),
        Preset(
          id: UUID(4),
          name: "Chill",
          climateMode: .cool,
          primaryTemperature: 21,
          fanSpeed: .low,
          oscillates: false,
          createdAt: now,
          updatedAt: now
        ),
      ]
    )
  }

  @Test func theListHidesDeletedPresetsAndIsInNameOrder() throws {
    let database = try database(with: [
      preset(1, "item 10", climateMode: .allOff),
      preset(2, "Old", climateMode: .allOff, deletedAt: created),
      preset(3, "item 2", climateMode: .allOff),
      preset(4, "Apple", climateMode: .allOff),
      preset(5, "banana", climateMode: .allOff),
    ])

    let listed = try database.read { try Preset.listed.fetchAll($0) }

    #expect(listed.map(\.name) == ["Apple", "banana", "item 2", "item 10"])
  }

  @Test func renameKeepsAnUnknownValue() throws {
    let unknown = preset(
      1,
      "Quick Warm Up",
      climateMode: .unknown("boost"),
      primaryTemperature: 24,
      fanSpeed: FanSpeed(rawValue: "turbo"),
      oscillates: true,
      brightness: 7
    )
    let database = try database(with: [unknown])

    try database.write { try Preset.rename(UUID(1), to: "Fast Heat", now: now, in: $0) }

    let row = try database.read { try Preset.find(UUID(1)).fetchOne($0) }
    var expected = unknown
    expected.name = "Fast Heat"
    expected.updatedAt = now
    #expect(row == expected)
    let stored = try database.read { db in
      try #sql(#"SELECT "climateMode" || ' ' || "fanSpeed" FROM "presets""#, as: String.self).fetchOne(db)
    }
    #expect(stored == "boost turbo")
  }

  @Test func deleteSetsDeletedAt() throws {
    let database = try database(with: [preset(1, climateMode: .allOff), preset(2, climateMode: .allOff)])

    try database.write { try Preset.softDelete(UUID(1), now: now, in: $0) }

    let rows = try database.read { try Preset.order(by: \.id).fetchAll($0) }
    #expect(rows.map(\.deletedAt) == [now, nil])
    #expect(rows.map(\.updatedAt) == [now, created])
    #expect(try database.read { try Preset.listed.fetchAll($0) }.map(\.id) == [UUID(2)])
  }

  @Test func restoreClearsIt() throws {
    let database = try database(with: [preset(1, climateMode: .allOff, deletedAt: created)])

    try database.write { try Preset.restore(UUID(1), now: now, in: $0) }

    let row = try database.read { try Preset.find(UUID(1)).fetchOne($0) }
    #expect(row?.deletedAt == nil)
    #expect(row?.updatedAt == now)
    #expect(try database.read { try Preset.recentlyDeleted.fetchAll($0) } == [])
  }

  @Test func recentlyDeletedIsNewestFirst() throws {
    let database = try database(with: [
      preset(1, "Older", climateMode: .allOff, deletedAt: created),
      preset(2, "Live", climateMode: .allOff),
      preset(3, "Newer", climateMode: .allOff, deletedAt: now),
      preset(4, "Same time", climateMode: .allOff, deletedAt: created),
    ])

    let deleted = try database.read { try Preset.recentlyDeleted.fetchAll($0) }

    #expect(deleted.map(\.name) == ["Newer", "Older", "Same time"])
  }

  @Test func aDeletedPresetKeepsItsName() throws {
    let deleted = preset(1, "Old Name", climateMode: .allOff, deletedAt: created)
    let database = try database(with: [deleted])

    try database.write { try Preset.rename(UUID(1), to: "New Name", now: now, in: $0) }

    #expect(try database.read { try Preset.find(UUID(1)).fetchOne($0) } == deleted)
  }

  @Test func deletingTwiceKeepsTheFirstDate() throws {
    let deleted = preset(1, climateMode: .allOff, deletedAt: created)
    let database = try database(with: [deleted])

    try database.write { try Preset.softDelete(UUID(1), now: now, in: $0) }

    #expect(try database.read { try Preset.find(UUID(1)).fetchOne($0) } == deleted)
  }

  @Test func restoringALivePresetChangesNothing() throws {
    let live = preset(1, climateMode: .allOff)
    let database = try database(with: [live])

    try database.write { try Preset.restore(UUID(1), now: now, in: $0) }

    #expect(try database.read { try Preset.find(UUID(1)).fetchOne($0) } == live)
  }
}
