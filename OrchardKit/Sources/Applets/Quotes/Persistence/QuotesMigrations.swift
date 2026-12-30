import SQLiteData

/// Quotes' schema, one migration for each version.
///
/// Migrations only add, and a merged migration never changes, not even its
/// identifier. A new version also adds its SQL text in
/// `OrchardKit/Tests/QuotesAppletTests/ShippedSchemas/`. ``QuotesDatabase``
/// backs up a database with rows before it runs a pending migration (see the
/// `applet-persistence` skill).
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
    migrator.registerMigration("v2: create favorites") { db in
      try #sql(
        """
        CREATE TABLE "favorites" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "quoteID" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
          "date" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
          "createdAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
          "updatedAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
          "deletedAt" TEXT
        ) STRICT
        """
      )
      .execute(db)
      // One favorite for each day that was a favorite, with that day's quote
      // and date. `isFavorite` stays, and nothing reads it after this.
      try #sql(
        """
        INSERT INTO "favorites" ("quoteID", "date")
        SELECT "quoteID", "date" FROM "deliveries" WHERE "isFavorite"
        """
      )
      .execute(db)
    }
    return migrator
  }
}
