import SQLiteData

/// Quotes' schema, one migration for each version.
///
/// Migrations only add, and a merged migration never changes, not even its
/// identifier. A new version also adds its SQL text in
/// `OrchardKit/Tests/QuotesAppletTests/ShippedSchemas/`, and a backup before it
/// migrates (see the `applet-persistence` skill).
enum QuotesMigrations {
  static var migrator: DatabaseMigrator {
    var migrator = DatabaseMigrator()
    migrator.registerMigration("v1: create deliveries") { db in
      try #sql(
        """
        CREATE TABLE "deliveries" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "date" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
          "quoteID" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
          "scheduledAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
          "openedAt" TEXT,
          "isFavorite" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0
        ) STRICT
        """
      )
      .execute(db)
    }
    return migrator
  }
}
