import Dependencies
import Foundation
import OrchardTestSupport
import SQLiteData
import Testing

@testable import ComfortZoneApplet

@Suite struct ComfortZoneMigrationTests {
  /// The presets of the version 1 schema: climate, lights, deleted, and a
  /// configuration that version 1 does not know.
  func versionOnePresets() throws -> [Preset] {
    [
      Preset(
        id: UUID(1),
        name: "Winter Evening",
        climateMode: .heatBoth,
        primaryTemperature: 21.5,
        secondaryTemperature: 19,
        fanSpeed: .medium,
        oscillates: true,
        createdAt: try .utc("2026-12-01T08:00:00.000"),
        updatedAt: try .utc("2026-12-02T09:30:00.250")
      ),
      Preset(
        id: UUID(2),
        name: "Reading",
        lightsMode: .dim,
        brightness: 40,
        createdAt: try .utc("2026-12-01T08:01:00.000"),
        updatedAt: try .utc("2026-12-01T08:01:00.000")
      ),
      Preset(
        id: UUID(3),
        name: "Summer Night",
        climateMode: .cool,
        primaryTemperature: 22,
        fanSpeed: .auto,
        oscillates: false,
        createdAt: try .utc("2026-12-01T08:02:00.000"),
        updatedAt: try .utc("2026-12-04T10:00:00.000"),
        deletedAt: try .utc("2026-12-04T10:00:00.000")
      ),
      Preset(
        id: UUID(4),
        name: "Quick Warm Up",
        climateMode: .unknown("boost"),
        primaryTemperature: 24,
        fanSpeed: .high,
        oscillates: true,
        createdAt: try .utc("2026-12-01T08:03:00.000"),
        updatedAt: try .utc("2026-12-01T08:03:00.000")
      ),
    ]
  }

  /// The favorite zones of the version 1 schema: two rows for one zone, one of
  /// them deleted, and a zone of another home.
  func versionOneFavorites() throws -> [FavoriteZone] {
    [
      FavoriteZone(
        id: UUID(17),
        homeName: "Willow House",
        zoneName: "Downstairs",
        createdAt: try .utc("2026-12-01T08:00:00.000"),
        updatedAt: try .utc("2026-12-03T07:00:00.000"),
        deletedAt: try .utc("2026-12-03T07:00:00.000")
      ),
      FavoriteZone(
        id: UUID(18),
        homeName: "Willow House",
        zoneName: "Downstairs",
        createdAt: try .utc("2026-12-05T08:00:00.000"),
        updatedAt: try .utc("2026-12-05T08:00:00.000")
      ),
      FavoriteZone(
        id: UUID(19),
        homeName: "Birch Cottage",
        zoneName: "Upstairs",
        createdAt: try .utc("2026-12-01T09:00:00.000"),
        updatedAt: try .utc("2026-12-01T09:00:00.000")
      ),
    ]
  }

  @Test func versionOneKeepsItsRows() throws {
    let file = try temporaryFolder().appending(component: ComfortZoneDatabase.path)
    try ShippedSchema.comfortZoneV1.write(to: file, configuration: ComfortZoneDatabase.configuration)

    let database = try openFile(at: file)

    let presets = try database.read { try Preset.order(by: \.id).fetchAll($0) }
    let favorites = try database.read { try FavoriteZone.order(by: \.id).fetchAll($0) }
    #expect(presets == (try versionOnePresets()))
    #expect(favorites == (try versionOneFavorites()))
    #expect(presets.map(\.climateMode?.rawValue) == ["heatBoth", nil, "cool", "boost"])
    #expect(presets.map(\.content).last == .needsNewerVersion)
    let isFavorite = try database.read { db in
      (
        try FavoriteZone.isFavorite(home: "Willow House", zone: "Downstairs", in: db),
        try FavoriteZone.isFavorite(home: "Birch Cottage", zone: "Upstairs", in: db)
      )
    }
    #expect(isFavorite == (true, true))
    let deleted = try database.read { db in
      try #sql(
        #"""
        SELECT "deletedAt" FROM "presets" WHERE "id" = '00000000-0000-0000-0000-000000000003'
        """#,
        as: String?.self
      )
      .fetchOne(db)
    }
    #expect(deleted == "2026-12-04 10:00:00.000")
  }
}
