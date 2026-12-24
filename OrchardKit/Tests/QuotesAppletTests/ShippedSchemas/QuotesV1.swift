import OrchardTestSupport

extension ShippedSchema {
  /// A past day that was opened and is a favourite, a past day that was never
  /// opened, today, and a future day that is only scheduled.
  static let quotesV1 = ShippedSchema(
    version: 1,
    sql: """
      CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);
      INSERT INTO grdb_migrations VALUES ('v1: create deliveries');
      CREATE TABLE "deliveries" (
        "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
        "date" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
        "quoteID" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
        "scheduledAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
        "openedAt" TEXT,
        "isFavorite" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0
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
      """
  )
}
