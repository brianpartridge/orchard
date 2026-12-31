import OrchardTestSupport

extension ShippedSchema {
  /// A climate preset, a lights preset, a deleted preset, a preset with a
  /// configuration that version 1 does not know, two rows for one favorite zone
  /// with one of them deleted, and a favorite of another home.
  static let comfortZoneV1 = ShippedSchema(
    version: 1,
    sql: """
      CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);
      INSERT INTO grdb_migrations VALUES ('v1: create presets and favoriteZones');
      CREATE TABLE "favoriteZones" (
        "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
        "homeName" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
        "zoneName" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
        "createdAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
        "updatedAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
        "deletedAt" TEXT
      ) STRICT;
      CREATE TABLE "presets" (
        "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
        "name" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
        "climateMode" TEXT,
        "primaryTemperature" REAL,
        "secondaryTemperature" REAL,
        "fanSpeed" TEXT,
        "oscillates" INTEGER,
        "lightsMode" TEXT,
        "brightness" INTEGER,
        "createdAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
        "updatedAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
        "deletedAt" TEXT
      ) STRICT;
      INSERT INTO "presets" VALUES
        ('00000000-0000-0000-0000-000000000001', 'Winter Evening', 'heatBoth', 21.5, 19.0, 'medium', 1,
         NULL, NULL, '2026-12-01 08:00:00.000', '2026-12-02 09:30:00.250', NULL),
        ('00000000-0000-0000-0000-000000000002', 'Reading', NULL, NULL, NULL, NULL, NULL,
         'dim', 40, '2026-12-01 08:01:00.000', '2026-12-01 08:01:00.000', NULL),
        ('00000000-0000-0000-0000-000000000003', 'Summer Night', 'cool', 22.0, NULL, 'auto', 0,
         NULL, NULL, '2026-12-01 08:02:00.000', '2026-12-04 10:00:00.000', '2026-12-04 10:00:00.000'),
        ('00000000-0000-0000-0000-000000000004', 'Quick Warm Up', 'boost', 24.0, NULL, 'high', 1,
         NULL, NULL, '2026-12-01 08:03:00.000', '2026-12-01 08:03:00.000', NULL);
      INSERT INTO "favoriteZones" VALUES
        ('00000000-0000-0000-0000-000000000011', 'Willow House', 'Downstairs',
         '2026-12-01 08:00:00.000', '2026-12-03 07:00:00.000', '2026-12-03 07:00:00.000'),
        ('00000000-0000-0000-0000-000000000012', 'Willow House', 'Downstairs',
         '2026-12-05 08:00:00.000', '2026-12-05 08:00:00.000', NULL),
        ('00000000-0000-0000-0000-000000000013', 'Birch Cottage', 'Upstairs',
         '2026-12-01 09:00:00.000', '2026-12-01 09:00:00.000', NULL);
      """
  )
}
