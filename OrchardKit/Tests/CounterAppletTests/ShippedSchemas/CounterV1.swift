import OrchardTestSupport

extension ShippedSchema {
  /// One normal counter, one negative, one at the largest number and one deleted.
  static let counterV1 = ShippedSchema(
    version: 1,
    sql: """
      CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);
      INSERT INTO grdb_migrations VALUES ('v1: create counters');
      CREATE TABLE "counters" (
        "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
        "title" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
        "count" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0,
        "position" REAL NOT NULL ON CONFLICT REPLACE DEFAULT 0,
        "createdAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
        "updatedAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
        "deletedAt" TEXT
      ) STRICT;
      INSERT INTO "counters" VALUES
        ('00000000-0000-0000-0000-000000000001', 'Coffee', 3, 1.0,
         '2026-12-01 08:00:00.000', '2026-12-02 09:30:00.250', NULL),
        ('00000000-0000-0000-0000-000000000002', 'Degrees outside', -12, 2.0,
         '2026-12-01 08:01:00.000', '2026-12-03 07:15:00.000', NULL),
        ('00000000-0000-0000-0000-000000000003', 'Largest', 9223372036854775807, 2.5,
         '2026-12-01 08:02:00.000', '2026-12-01 08:02:00.000', NULL),
        ('00000000-0000-0000-0000-000000000004', 'Deleted', 7, 3.0,
         '2026-12-01 08:03:00.000', '2026-12-04 10:00:00.000', '2026-12-04 10:00:00.000');
      """
  )
}
