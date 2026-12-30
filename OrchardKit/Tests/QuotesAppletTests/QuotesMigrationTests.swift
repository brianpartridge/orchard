import Dependencies
import Foundation
import OrchardTestSupport
import Platform
import SQLiteData
import Testing

@testable import QuotesApplet

@MainActor
@Suite struct QuotesMigrationTests {
  let paths: AppletPaths
  var file: URL { paths.sandbox.appending(component: QuotesDatabase.path) }
  var backup: URL { paths.sandbox.appending(components: "Backups", "before-migration", "quotes.sqlite") }

  init() throws {
    paths = try temporaryQuotesPaths()
  }

  /// The days of the version 1 and 2 schemas: a past day that was opened and
  /// is a favorite in version 1, a past day that was never opened, today,
  /// and a future day that is only scheduled.
  func shippedDays() throws -> [Delivery] {
    [
      Delivery(
        id: UUID(1),
        date: "2026-12-09",
        quoteID: "austen-persuasion-01",
        scheduledAt: try .utc("2026-12-09T08:00:00.000"),
        openedAt: try .utc("2026-12-09T08:04:12.250")
      ),
      Delivery(
        id: UUID(2),
        date: "2026-12-10",
        quoteID: "dickens-two-cities-01",
        scheduledAt: try .utc("2026-12-10T08:00:00.000"),
        openedAt: nil
      ),
      Delivery(
        id: UUID(3),
        date: "2026-12-11",
        quoteID: "eliot-middlemarch-02",
        scheduledAt: try .utc("2026-12-11T07:30:00.000"),
        openedAt: try .utc("2026-12-11T07:31:00.000")
      ),
      Delivery(
        id: UUID(4),
        date: "2026-12-12",
        quoteID: "thoreau-walden-03",
        scheduledAt: try .utc("2026-12-12T07:30:00.000"),
        openedAt: nil
      ),
    ]
  }

  /// Each day as text, with `isFavorite`, which only these tests read.
  func storedDays(in database: any DatabaseReader) throws -> [String] {
    try database.read { db in
      try #sql(
        #"""
        SELECT "id" || ' ' || "date" || ' ' || coalesce("openedAt", '-') || ' ' || "isFavorite"
        FROM "deliveries" ORDER BY "date"
        """#,
        as: String.self
      )
      .fetchAll(db)
    }
  }

  let storedShippedDays = [
    "00000000-0000-0000-0000-000000000001 2026-12-09 2026-12-09 08:04:12.250 1",
    "00000000-0000-0000-0000-000000000002 2026-12-10 - 0",
    "00000000-0000-0000-0000-000000000003 2026-12-11 2026-12-11 07:31:00.000 0",
    "00000000-0000-0000-0000-000000000004 2026-12-12 - 0",
  ]

  func migrations(in database: any DatabaseReader) throws -> [String] {
    try database.read { db in
      try #sql(#"SELECT "identifier" FROM "grdb_migrations" ORDER BY "identifier""#, as: String.self)
        .fetchAll(db)
    }
  }

  /// A read-only connection to the file at `url`.
  func readOnly(_ url: URL) throws -> DatabaseQueue {
    var configuration = Configuration()
    configuration.readonly = true
    return try DatabaseQueue(path: url.path(percentEncoded: false), configuration: configuration)
  }

  @Test func versionOneKeepsItsRows() throws {
    try ShippedSchema.quotesV1.write(to: file, configuration: QuotesDatabase.configuration)

    let database = try openFile(at: file, files: .live(paths: paths))

    #expect(try database.read { try Delivery.order(by: \.date).fetchAll($0) } == (try shippedDays()))
    #expect(try storedDays(in: database) == storedShippedDays)
  }

  @Test func versionTwoCopiesEachFavorite() throws {
    try ShippedSchema.quotesV1.write(to: file, configuration: QuotesDatabase.configuration)

    let database = try openFile(at: file, files: .live(paths: paths))

    let favorites = try database.read { try Favorite.all.fetchAll($0) }
    let favorite = try #require(favorites.first)
    #expect(favorites.count == 1)
    #expect(favorite.quoteID == "austen-persuasion-01")
    #expect(favorite.date == "2026-12-09")
    #expect(favorite.deletedAt == nil)
    #expect(favorite.updatedAt == favorite.createdAt)
    let id = try database.read { db in
      try #sql(#"SELECT "id" FROM "favorites""#, as: String.self).fetchOne(db)
    }
    #expect(id == favorite.id.uuidString.lowercased())
    // The days are unchanged.
    #expect(try storedDays(in: database) == storedShippedDays)
    #expect(try database.read { try Favorite.isFavorite(quoteID: "austen-persuasion-01", in: $0) })
  }

  @Test func versionTwoKeepsItsRows() throws {
    try ShippedSchema.quotesV2.write(to: file, configuration: QuotesDatabase.configuration)

    let database = try openFile(at: file, files: .live(paths: paths))

    #expect(try storedDays(in: database) == storedShippedDays)
    let favorites = try database.read { try Favorite.order(by: \.id).fetchAll($0) }
    #expect(
      favorites == [
        Favorite(
          id: try #require(UUID(uuidString: "00000000-0000-0000-0000-0000000000f1")),
          quoteID: "austen-persuasion-01",
          date: "2026-12-09",
          createdAt: try .utc("2026-12-20T09:00:00.000"),
          updatedAt: try .utc("2026-12-20T09:00:00.000")
        ),
        Favorite(
          id: try #require(UUID(uuidString: "00000000-0000-0000-0000-0000000000f2")),
          quoteID: "future-quote-01",
          date: "2026-12-05",
          createdAt: try .utc("2026-12-05T08:10:00.000"),
          updatedAt: try .utc("2026-12-05T08:10:00.000")
        ),
        Favorite(
          id: try #require(UUID(uuidString: "00000000-0000-0000-0000-0000000000f3")),
          quoteID: "dickens-two-cities-01",
          date: "2026-12-10",
          createdAt: try .utc("2026-12-10T08:01:00.000"),
          updatedAt: try .utc("2026-12-10T21:15:30.500"),
          deletedAt: try .utc("2026-12-10T21:15:30.500")
        ),
        Favorite(
          id: try #require(UUID(uuidString: "00000000-0000-0000-0000-0000000000f4")),
          quoteID: "eliot-middlemarch-02",
          date: "2026-12-11",
          createdAt: try .utc("2026-12-11T07:32:00.000"),
          updatedAt: try .utc("2026-12-11T07:32:00.000")
        ),
        Favorite(
          id: try #require(UUID(uuidString: "00000000-0000-0000-0000-0000000000f5")),
          quoteID: "eliot-middlemarch-02",
          date: "2026-12-01",
          createdAt: try .utc("2026-12-01T08:00:00.000"),
          updatedAt: try .utc("2026-12-01T08:00:00.000")
        ),
      ]
    )
    #expect(
      try database.read { try Favorite.quoteIDs(in: $0) }
        == ["austen-persuasion-01", "future-quote-01", "eliot-middlemarch-02"]
    )
    // Nothing was pending, so there is no backup.
    #expect(
      !FileManager.default.fileExists(
        atPath: paths.sandbox.appending(component: "Backups").path(percentEncoded: false)
      )
    )
  }

  @Test func theBackupHasTheOldRows() throws {
    try ShippedSchema.quotesV1.write(to: file, configuration: QuotesDatabase.configuration)

    let opened = openQuotes(paths: paths)

    #expect(opened.status == .open)
    // The partial file became the backup.
    #expect(
      try FileManager.default.contentsOfDirectory(
        atPath: paths.sandbox.appending(components: "Backups", "before-migration").path(percentEncoded: false)
      ) == ["quotes.sqlite"]
    )
    // The copy is in WAL mode with no `-wal` file, which a read-only connection cannot open.
    let backup = try DatabaseQueue(path: backup.path(percentEncoded: false))
    #expect(try migrations(in: backup) == ["v1: create deliveries"])
    #expect(try storedDays(in: backup) == storedShippedDays)
    // The database itself migrated.
    let database = try #require(opened.database)
    #expect(try migrations(in: database) == ["v1: create deliveries", "v2: create favorites"])
  }

  @Test func aFailedBackupStopsTheMigration() throws {
    try ShippedSchema.quotesV1.write(to: file, configuration: QuotesDatabase.configuration)

    let opened = openQuotes(paths: paths, files: filesWhereMovesFail(paths: paths))

    // Quotes shows "Your quotes are safe".
    #expect(opened.status == .unavailable)
    #expect(throws: QuotesDatabaseError.backupFailed) {
      try openFile(at: file, files: filesWhereMovesFail(paths: paths))
    }
    let database = try readOnly(file)
    #expect(try migrations(in: database) == ["v1: create deliveries"])
    #expect(try storedDays(in: database) == storedShippedDays)
    #expect(!FileManager.default.fileExists(atPath: backup.path(percentEncoded: false)))
  }

  @Test func aNewDatabaseNeedsNoBackup() throws {
    let opened = openQuotes(paths: paths, files: filesWhereMovesFail(paths: paths))

    #expect(opened.status == .open)
    #expect(
      !FileManager.default.fileExists(
        atPath: paths.sandbox.appending(components: "Backups", "before-migration").path(percentEncoded: false)
      )
    )
  }
}
