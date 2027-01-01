import SQLiteData

/// Comfort Zone's schema, one migration for each version.
///
/// Migrations only add, and a merged migration never changes, not even its
/// identifier. A new version also adds its SQL text in
/// `OrchardKit/Tests/ComfortZoneAppletTests/ShippedSchemas/`, and a backup
/// before it migrates (see the `applet-persistence` skill).
enum ComfortZoneMigrations {
  static var migrator: DatabaseMigrator {
    var migrator = DatabaseMigrator()
    migrator.registerMigration("v1: create presets and favoriteZones") { db in
      try #sql(
        """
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
        ) STRICT
        """
      )
      .execute(db)
      try #sql(
        """
        CREATE TABLE "favoriteZones" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "homeName" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
          "zoneName" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
          "createdAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
          "updatedAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
          "deletedAt" TEXT
        ) STRICT
        """
      )
      .execute(db)
    }
    return migrator
  }
}
