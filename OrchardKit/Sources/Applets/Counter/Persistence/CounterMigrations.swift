import SQLiteData

/// Counter's schema, one migration for each version.
///
/// Migrations only add, and a merged migration never changes, not even its
/// identifier. A new version also adds its SQL text in
/// `OrchardKit/Tests/CounterAppletTests/ShippedSchemas/`, and a backup before it
/// migrates (see the `applet-persistence` skill).
enum CounterMigrations {
  static var migrator: DatabaseMigrator {
    var migrator = DatabaseMigrator()
    migrator.registerMigration("v1: create counters") { db in
      try #sql(
        """
        CREATE TABLE "counters" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "title" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
          "count" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0,
          "position" REAL NOT NULL ON CONFLICT REPLACE DEFAULT 0,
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
