import Dependencies
import Foundation
import Platform
import SQLiteData
import Testing

@testable import CounterApplet

/// Counter writes one backup of its database a day when it opens, and keeps
/// the newest 7. The device's day is 2026-12-27, from ``TestDevice``.
@MainActor
@Suite struct CounterBackupTests {
  let paths: AppletPaths
  var backups: URL { paths.sandbox.appending(components: "Backups", "automatic") }

  init() throws {
    paths = try temporaryCounterPaths()
  }

  /// Makes Counter's database in the sandbox with `write`.
  func makeDatabase(write: (Database) throws -> Void) throws {
    let database = try openFile(at: paths.sandbox.appending(component: "counter.sqlite"))
    try database.write(write)
    try checkpointAndClose(database)
  }

  func insertCounter(_ db: Database, id: Int = 1, title: String = "Coffee", deleted: Bool = false) throws {
    try Counter.insert {
      Counter(
        id: UUID(id),
        title: title,
        count: 3,
        position: Double(id),
        createdAt: Date(timeIntervalSince1970: 0),
        updatedAt: Date(timeIntervalSince1970: 0),
        deletedAt: deleted ? Date(timeIntervalSince1970: 60) : nil
      )
    }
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

  /// Every counter in the backup `name`, deleted ones too.
  func counters(inBackup name: String) throws -> [Counter] {
    let database = try DatabaseQueue(path: backups.appending(component: name).path(percentEncoded: false))
    defer { try? database.close() }
    return try database.read { try Counter.order(by: \.position).fetchAll($0) }
  }

  func date(_ text: String) throws -> Date {
    try Date.utc(text)
  }

  @Test func theFirstOpenOfADayWritesABackup() throws {
    try makeDatabase { try insertCounter($0) }

    let opened = openCounter(paths: paths)

    #expect(opened.status == .open)
    #expect(try backupNames() == ["2026-12-27.sqlite"])
    let migrations = try DatabaseQueue(
      path: backups.appending(component: "2026-12-27.sqlite").path(percentEncoded: false)
    )
    .read { try String.fetchAll($0, sql: #"SELECT "identifier" FROM "grdb_migrations""#) }
    #expect(migrations == ["v1: create counters"])
  }

  @Test func aSecondOpenThatDayWritesNone() throws {
    try makeDatabase { try insertCounter($0) }
    let first = try #require(openCounter(paths: paths).database)
    try first.write { try insertCounter($0, id: 2, title: "Tea") }

    let opened = openCounter(paths: paths, now: try date("2026-12-28T07:59:59.000"))

    #expect(opened.status == .open)
    #expect(try opened.database?.read { try Counter.all.fetchCount($0) } == 2)
    #expect(try backupNames() == ["2026-12-27.sqlite"])
    #expect(try counters(inBackup: "2026-12-27.sqlite").map(\.title) == ["Coffee"])
  }

  @Test func theNextDayWritesANewBackup() throws {
    try makeDatabase { try insertCounter($0) }
    _ = openCounter(paths: paths)

    _ = openCounter(paths: paths, now: try date("2026-12-28T08:00:00.000"))

    #expect(try backupNames() == ["2026-12-27.sqlite", "2026-12-28.sqlite"])
  }

  @Test func theEighthDayReplacesTheOldest() throws {
    try makeDatabase { try insertCounter($0) }
    try makeBackups(
      "2026-12-20.sqlite",
      "2026-12-21-empty.sqlite",
      "2026-12-22.sqlite",
      "2026-12-23.sqlite",
      "2026-12-24.sqlite",
      "2026-12-25.sqlite",
      "2026-12-26.sqlite"
    )

    _ = openCounter(paths: paths)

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
    #expect(try counters(inBackup: "2026-12-27.sqlite").map(\.title) == ["Coffee"])
  }

  @Test func anEmptyDatabaseNeverReplacesABackupWithRows() throws {
    try makeDatabase { _ in }
    try makeBackups(
      "2026-12-20.sqlite",
      "2026-12-21.sqlite",
      "2026-12-22.sqlite",
      "2026-12-23.sqlite",
      "2026-12-24.sqlite",
      "2026-12-25.sqlite",
      "2026-12-26.sqlite"
    )

    let opened = openCounter(paths: paths)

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

  @Test func anEmptyDatabaseReplacesAnEmptyBackup() throws {
    try makeDatabase { _ in }
    try makeBackups(
      "2026-12-20.sqlite",
      "2026-12-21.sqlite",
      "2026-12-22-empty.sqlite",
      "2026-12-23.sqlite",
      "2026-12-24-empty.sqlite",
      "2026-12-25.sqlite",
      "2026-12-26.sqlite"
    )

    _ = openCounter(paths: paths)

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
    #expect(try counters(inBackup: "2026-12-27-empty.sqlite") == [])
  }

  @Test func anEmptyDatabaseWithFewerThanSevenBackupsWritesAnEmptyBackup() throws {
    try makeDatabase { _ in }
    try makeBackups("2026-12-26.sqlite")

    _ = openCounter(paths: paths)

    #expect(try backupNames() == ["2026-12-26.sqlite", "2026-12-27-empty.sqlite"])
  }

  @Test func deletedCountersCountAsRows() throws {
    try makeDatabase { try insertCounter($0, deleted: true) }

    _ = openCounter(paths: paths)

    #expect(try backupNames() == ["2026-12-27.sqlite"])
    #expect(try counters(inBackup: "2026-12-27.sqlite").map(\.title) == ["Coffee"])
  }

  @Test func otherFilesAreNeverReplaced() throws {
    try makeDatabase { try insertCounter($0) }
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

    _ = openCounter(paths: paths)
    _ = openCounter(paths: paths, now: try date("2026-12-28T08:00:00.000"))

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

  @Test func aBackupHasTheSameRows() throws {
    try makeDatabase { db in
      try insertCounter(db, id: 1, title: "Coffee")
      try insertCounter(db, id: 2, title: "Tea", deleted: true)
      try insertCounter(db, id: 3, title: "Water")
    }

    let opened = openCounter(paths: paths)

    let rows = try opened.database?.read { try Counter.order(by: \.position).fetchAll($0) }
    #expect(rows?.count == 3)
    #expect(try counters(inBackup: "2026-12-27.sqlite") == rows)
  }

  @Test func aFailedCopyKeepsTheOlderBackups() throws {
    try makeDatabase { try insertCounter($0) }
    try makeBackups(
      "2026-12-20.sqlite",
      "2026-12-21.sqlite",
      "2026-12-22.sqlite",
      "2026-12-23.sqlite",
      "2026-12-24.sqlite",
      "2026-12-25.sqlite",
      "2026-12-26.sqlite"
    )
    let live = AppletFiles.live(paths: paths)
    let files = AppletFiles(
      read: { try live.read($0) },
      write: { try live.write($0, to: $1) },
      move: { _, _ in throw POSIXError(.EIO) },
      list: { try live.list($0) },
      moveAside: { try live.moveAside($0, reason: $1) },
      url: { try live.url(for: $0) }
    )

    let opened = openCounter(paths: paths, files: files)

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
        "partial.sqlite",
      ]
    )
    #expect(try text(of: "2026-12-20.sqlite") == "2026-12-20.sqlite")
    #expect(try text(of: "2026-12-26.sqlite") == "2026-12-26.sqlite")
  }

  @Test func aDatabaseThatDidNotOpenGetsNoBackup() throws {
    let damaged = Data("This is not a database.".utf8)
    try damaged.write(to: paths.sandbox.appending(component: "counter.sqlite"))

    let opened = openCounter(paths: paths)

    #expect(opened.status == .unavailable)
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: paths.sandbox.path(percentEncoded: false)) == [
        "counter.sqlite"
      ]
    )
  }

  @Test(arguments: [
    ("2026-12-28T07:59:59.999", "2026-12-27"),
    ("2026-12-28T08:00:00.000", "2026-12-28"),
  ])
  func theDayIsInTheDevicesTimeZone(now: String, day: String) throws {
    #expect(
      CounterBackups.day(of: try date(now), timeZone: TestDevice.timeZone)
        == day
    )
  }
}
