import OrchardTestSupport

extension ShippedSchema {
  /// The days of version 1, and in `favorites`: the favorite that version 1
  /// had, a favorite whose quote this build does not have, a deleted favorite,
  /// and two rows for one quote, as after a sync of two devices.
  static let quotesV2 = ShippedSchema(
    version: 2,
    sql: """
      CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);
      INSERT INTO grdb_migrations VALUES ('v1: create deliveries');
      INSERT INTO grdb_migrations VALUES ('v2: create favorites');
      CREATE TABLE "deliveries" (
        "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
        "date" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
        "quoteID" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
        "scheduledAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
        "openedAt" TEXT,
        "isFavorite" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0
      ) STRICT;
      CREATE TABLE "favorites" (
        "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
        "quoteID" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
        "date" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
        "createdAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
        "updatedAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
        "deletedAt" TEXT
      ) STRICT;
      INSERT INTO "deliveries" VALUES
        ('00000000-0000-0000-0000-000000000001', '2026-12-09', 'austen-persuasion-01',
         '2026-12-09 08:00:00.000', '2026-12-09 08:04:12.250', 1),
        ('00000000-0000-0000-0000-000000000002', '2026-12-10', 'dickens-two-cities-01',
         '2026-12-10 08:00:00.000', NULL, 0),
        ('00000000-0000-0000-0000-000000000003', '2026-12-11', 'eliot-middlemarch-02',
         '2026-12-11 07:30:00.000', '2026-12-11 07:31:00.000', 0),
        ('00000000-0000-0000-0000-000000000004', '2026-12-12', 'thoreau-walden-03',
         '2026-12-12 07:30:00.000', NULL, 0);
      INSERT INTO "favorites" VALUES
        ('00000000-0000-0000-0000-0000000000f1', 'austen-persuasion-01', '2026-12-09',
         '2026-12-20 09:00:00.000', '2026-12-20 09:00:00.000', NULL),
        ('00000000-0000-0000-0000-0000000000f2', 'future-quote-01', '2026-12-05',
         '2026-12-05 08:10:00.000', '2026-12-05 08:10:00.000', NULL),
        ('00000000-0000-0000-0000-0000000000f3', 'dickens-two-cities-01', '2026-12-10',
         '2026-12-10 08:01:00.000', '2026-12-10 21:15:30.500', '2026-12-10 21:15:30.500'),
        ('00000000-0000-0000-0000-0000000000f4', 'eliot-middlemarch-02', '2026-12-11',
         '2026-12-11 07:32:00.000', '2026-12-11 07:32:00.000', NULL),
        ('00000000-0000-0000-0000-0000000000f5', 'eliot-middlemarch-02', '2026-12-01',
         '2026-12-01 08:00:00.000', '2026-12-01 08:00:00.000', NULL);
      """
  )
}
