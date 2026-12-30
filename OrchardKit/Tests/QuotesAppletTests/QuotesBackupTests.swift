import AppletKit
import Dependencies
import Foundation
import SQLiteData
import Testing

@testable import Platform
@testable import QuotesApplet

/// Quotes writes one backup of its database a day when it opens, and keeps
/// the newest 7. The device's day is 2026-12-27, from ``TestDevice``.
@MainActor
@Suite struct QuotesBackupTests {
  let paths: AppletPaths
  var backups: URL { paths.sandbox.appending(components: "Backups", "automatic") }

  init() throws {
    paths = try temporaryQuotesPaths()
  }

  /// Makes Quotes' database in the sandbox with `write`.
  func makeDatabase(write: (Database) throws -> Void) throws {
    let database = try openFile(at: paths.sandbox.appending(component: QuotesDatabase.path))
    try database.write(write)
    try checkpointAndClose(database)
  }

  func insertFavorite(
    _ db: Database,
    id: Int = 1,
    quoteID: String = "austen-persuasion-01",
    deleted: Bool = false
  )
    throws
  {
    try Favorite.insert {
      Favorite(
        id: UUID(id),
        quoteID: quoteID,
        date: "2026-12-11",
        createdAt: Date(timeIntervalSince1970: 0),
        updatedAt: Date(timeIntervalSince1970: 0),
        deletedAt: deleted ? Date(timeIntervalSince1970: 60) : nil
      )
    }
    .execute(db)
  }

  func insertDelivery(_ db: Database) throws {
    try #sql(
      #"INSERT INTO "deliveries" ("id", "date") VALUES ('00000000-0000-0000-0000-000000000001', '2026-12-11')"#
    )
    .execute(db)
  }

  /// Puts a file in the folder of the automatic backups, with its name as its text.
  func makeBackups(_ names: String...) throws {
    try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
    for name in names {
      try Data(name.utf8).write(to: backups.appending(component: name))
    }
  }

  /// The names in the folder of the automatic backups, sorted.
  func backupNames() throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: backups.path(percentEncoded: false)).sorted()
  }

  /// The text of a file from ``makeBackups(_:)``.
  func text(of name: String) throws -> String {
    try String(contentsOf: backups.appending(component: name), encoding: .utf8)
  }

  /// Every favorite in the backup `name`, deleted ones too.
  func favorites(inBackup name: String) throws -> [Favorite] {
    let database = try DatabaseQueue(path: backups.appending(component: name).path(percentEncoded: false))
    defer { try? database.close() }
    return try database.read { try Favorite.order(by: \.id).fetchAll($0) }
  }

  func date(_ text: String) throws -> Date {
    try Date.utc(text)
  }

  @Test func theFirstOpenOfADayWritesABackup() throws {
    try makeDatabase { try insertFavorite($0) }

    let opened = openQuotes(paths: paths)

    #expect(opened.status == .open)
    #expect(try backupNames() == ["2026-12-27.sqlite"])
    let migrations = try DatabaseQueue(
      path: backups.appending(component: "2026-12-27.sqlite").path(percentEncoded: false)
    )
    .read {
      try String.fetchAll($0, sql: #"SELECT "identifier" FROM "grdb_migrations" ORDER BY "identifier""#)
    }
    #expect(migrations == ["v1: create deliveries", "v2: create favorites"])
    #expect(try favorites(inBackup: "2026-12-27.sqlite").map(\.quoteID) == ["austen-persuasion-01"])
  }

  @Test func aSecondOpenThatDayWritesNone() throws {
    try makeDatabase { try insertFavorite($0) }
    let first = try #require(openQuotes(paths: paths).database)
    try first.write { try insertFavorite($0, id: 2, quoteID: "eliot-middlemarch-02") }

    let opened = openQuotes(paths: paths, now: try date("2026-12-28T07:59:59.000"))

    #expect(opened.status == .open)
    #expect(try opened.database?.read { try Favorite.all.fetchCount($0) } == 2)
    #expect(try backupNames() == ["2026-12-27.sqlite"])
    #expect(try favorites(inBackup: "2026-12-27.sqlite").map(\.quoteID) == ["austen-persuasion-01"])
  }

  @Test func theNextDayWritesANewBackup() throws {
    try makeDatabase { try insertFavorite($0) }
    _ = openQuotes(paths: paths)

    _ = openQuotes(paths: paths, now: try date("2026-12-28T08:00:00.000"))

    #expect(try backupNames() == ["2026-12-27.sqlite", "2026-12-28.sqlite"])
  }

  @Test func theEighthDayReplacesTheOldest() throws {
    try makeDatabase { try insertFavorite($0) }
    try makeBackups(
      "2026-12-20.sqlite",
      "2026-12-21-empty.sqlite",
      "2026-12-22.sqlite",
      "2026-12-23.sqlite",
      "2026-12-24.sqlite",
      "2026-12-25.sqlite",
      "2026-12-26.sqlite"
    )

    _ = openQuotes(paths: paths)

    #expect(
      try backupNames() == [
        "2026-12-21-empty.sqlite",
        "2026-12-22.sqlite",
        "2026-12-23.sqlite",
        "2026-12-24.sqlite",
        "2026-12-25.sqlite",
        "2026-12-26.sqlite",
        "2026-12-27.sqlite",
      ]
    )
    #expect(try text(of: "2026-12-21-empty.sqlite") == "2026-12-21-empty.sqlite")
    #expect(try text(of: "2026-12-26.sqlite") == "2026-12-26.sqlite")
    #expect(try favorites(inBackup: "2026-12-27.sqlite").map(\.quoteID) == ["austen-persuasion-01"])
  }

  @Test func noFavoritesNeverReplacesABackupWithFavorites() throws {
    // A day of `deliveries` is a row, but only `favorites` counts.
    try makeDatabase { try insertDelivery($0) }
    try makeBackups(
      "2026-12-20.sqlite",
      "2026-12-21.sqlite",
      "2026-12-22.sqlite",
      "2026-12-23.sqlite",
      "2026-12-24.sqlite",
      "2026-12-25.sqlite",
      "2026-12-26.sqlite"
    )

    let opened = openQuotes(paths: paths)

    #expect(opened.status == .open)
    #expect(
      try backupNames() == [
        "2026-12-20.sqlite",
        "2026-12-21.sqlite",
        "2026-12-22.sqlite",
        "2026-12-23.sqlite",
        "2026-12-24.sqlite",
        "2026-12-25.sqlite",
        "2026-12-26.sqlite",
      ]
    )
    #expect(try text(of: "2026-12-20.sqlite") == "2026-12-20.sqlite")
  }

  @Test func noFavoritesReplacesAnEmptyBackup() throws {
    try makeDatabase { try insertDelivery($0) }
    try makeBackups(
      "2026-12-20.sqlite",
      "2026-12-21.sqlite",
      "2026-12-22-empty.sqlite",
      "2026-12-23.sqlite",
      "2026-12-24-empty.sqlite",
      "2026-12-25.sqlite",
      "2026-12-26.sqlite"
    )

    _ = openQuotes(paths: paths)

    #expect(
      try backupNames() == [
        "2026-12-20.sqlite",
        "2026-12-21.sqlite",
        "2026-12-23.sqlite",
        "2026-12-24-empty.sqlite",
        "2026-12-25.sqlite",
        "2026-12-26.sqlite",
        "2026-12-27-empty.sqlite",
      ]
    )
    #expect(try text(of: "2026-12-20.sqlite") == "2026-12-20.sqlite")
    #expect(try text(of: "2026-12-24-empty.sqlite") == "2026-12-24-empty.sqlite")
    #expect(try favorites(inBackup: "2026-12-27-empty.sqlite") == [])
  }

  @Test func noFavoritesWithFewerThanSevenBackupsWritesAnEmptyBackup() throws {
    try makeDatabase { try insertDelivery($0) }
    try makeBackups("2026-12-26.sqlite")

    _ = openQuotes(paths: paths)

    #expect(try backupNames() == ["2026-12-26.sqlite", "2026-12-27-empty.sqlite"])
  }

  @Test func otherFilesAreNeverReplaced() throws {
    try makeDatabase { try insertFavorite($0) }
    try makeBackups(
      "2026-01-01-copy.sqlite",
      "2026-1-2.sqlite",
      "notes.txt",
      "2026-12-21.sqlite",
      "2026-12-22.sqlite",
      "2026-12-23.sqlite",
      "2026-12-24.sqlite",
      "2026-12-25.sqlite",
      "2026-12-26.sqlite"
    )

    _ = openQuotes(paths: paths)
    _ = openQuotes(paths: paths, now: try date("2026-12-28T08:00:00.000"))

    #expect(
      try backupNames() == [
        "2026-01-01-copy.sqlite",
        "2026-1-2.sqlite",
        "2026-12-22.sqlite",
        "2026-12-23.sqlite",
        "2026-12-24.sqlite",
        "2026-12-25.sqlite",
        "2026-12-26.sqlite",
        "2026-12-27.sqlite",
        "2026-12-28.sqlite",
        "notes.txt",
      ]
    )
    #expect(try text(of: "2026-01-01-copy.sqlite") == "2026-01-01-copy.sqlite")
    #expect(try text(of: "2026-1-2.sqlite") == "2026-1-2.sqlite")
    #expect(try text(of: "notes.txt") == "notes.txt")
  }

  @Test func deletedFavoritesCountAsRows() throws {
    try makeDatabase { try insertFavorite($0, deleted: true) }

    _ = openQuotes(paths: paths)

    #expect(try backupNames() == ["2026-12-27.sqlite"])
    #expect(try favorites(inBackup: "2026-12-27.sqlite").map(\.quoteID) == ["austen-persuasion-01"])
  }

  @Test func aBackupHasTheSameRows() throws {
    try makeDatabase { db in
      try insertDelivery(db)
      try insertFavorite(db, id: 1, quoteID: "austen-persuasion-01")
      try insertFavorite(db, id: 2, quoteID: "eliot-middlemarch-02", deleted: true)
    }

    let opened = openQuotes(paths: paths)

    let rows = try opened.database?.read { try Favorite.order(by: \.id).fetchAll($0) }
    #expect(rows?.count == 2)
    #expect(try favorites(inBackup: "2026-12-27.sqlite") == rows)
    let days = try DatabaseQueue(
      path: backups.appending(component: "2026-12-27.sqlite").path(percentEncoded: false)
    )
    .read { try Delivery.all.fetchAll($0).map(\.date) }
    #expect(days == ["2026-12-11"])
  }

  @Test func aFailedCopyKeepsTheOlderBackups() throws {
    try makeDatabase { try insertFavorite($0) }
    try makeBackups(
      "2026-12-20.sqlite",
      "2026-12-21.sqlite",
      "2026-12-22.sqlite",
      "2026-12-23.sqlite",
      "2026-12-24.sqlite",
      "2026-12-25.sqlite",
      "2026-12-26.sqlite"
    )

    let opened = openQuotes(paths: paths, files: filesWhereMovesFail(paths: paths))

    #expect(opened.status == .open)
    #expect(try opened.database?.read { try Favorite.all.fetchCount($0) } == 1)
    #expect(
      try backupNames() == [
        "2026-12-20.sqlite",
        "2026-12-21.sqlite",
        "2026-12-22.sqlite",
        "2026-12-23.sqlite",
        "2026-12-24.sqlite",
        "2026-12-25.sqlite",
        "2026-12-26.sqlite",
        "partial.sqlite",
      ]
    )
    #expect(try text(of: "2026-12-20.sqlite") == "2026-12-20.sqlite")
    #expect(try text(of: "2026-12-26.sqlite") == "2026-12-26.sqlite")
  }

  @Test func aDatabaseThatDidNotOpenGetsNoBackup() throws {
    let damaged = Data("This is not a database.".utf8)
    try damaged.write(to: paths.sandbox.appending(component: QuotesDatabase.path))

    let opened = openQuotes(paths: paths)

    #expect(opened.status == .unavailable)
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: paths.sandbox.path(percentEncoded: false)) == [
        "quotes.sqlite"
      ]
    )
  }

  @Test func theRefreshWritesTheDaysBackup() async throws {
    try makeDatabase { try insertFavorite($0) }
    let suite = quotesKeyValueStore()
    try suite.set(DeliverySettings(isOn: true), forKey: DeliverySettings.key)
    let center = InMemoryNotificationCenter()
    let quote = Quote(
      id: "austen-persuasion-01",
      text: "We none of us expect to be in smooth water all our days.",
      author: "Jane Austen",
      work: "Persuasion",
      year: 1817,
      source: "https://www.gutenberg.org/ebooks/105.html.images"
    )

    // The shell prepares Quotes' scope, then runs the task in it, with no session.
    try await withDependencies {
      $0.context = .live
      $0.appletFiles = .live(paths: paths)
      $0.date.now = TestDevice.now
      $0.timeZone = TestDevice.timeZone
      $0.calendar = Calendar(identifier: .gregorian)
      $0.uuid = .incrementing
      $0.keyValueStore = suite
      $0.notifications = .live(for: QuotesApplet.manifest, center: center.center, turn: NotificationTurn())
      $0.quoteProvider.quotes = { [quote] }
      $0.withRandomNumberGenerator = WithRandomNumberGenerator(SeededGenerator(seed: 0))
    } operation: {
      try await withDependencies {
        QuotesApplet.prepareDependencies(&$0)
      } operation: {
        try await QuotesApplet.refresh(task: QuotesApplet.refreshTask)
      }
    }

    #expect(try backupNames() == ["2026-12-27.sqlite"])
    #expect(try favorites(inBackup: "2026-12-27.sqlite").map(\.quoteID) == ["austen-persuasion-01"])
    // The task ran on the database that it backed up.
    #expect(center.pending.count == 14)
  }

  @Test(arguments: [
    ("2026-12-28T07:59:59.999", "2026-12-27"),
    ("2026-12-28T08:00:00.000", "2026-12-28"),
  ])
  func theDayIsInTheDevicesTimeZone(now: String, day: String) throws {
    #expect(QuotesBackups.day(of: try date(now), timeZone: TestDevice.timeZone) == day)
  }
}
