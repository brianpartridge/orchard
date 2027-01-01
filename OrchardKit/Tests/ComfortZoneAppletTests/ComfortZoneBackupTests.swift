import Dependencies
import Foundation
import Platform
import SQLiteData
import Testing

@testable import ComfortZoneApplet

/// Comfort Zone writes one backup of its database a day when it opens, and
/// keeps the newest 7. The device's day is 2026-12-27, from ``TestDevice``.
@MainActor
@Suite struct ComfortZoneBackupTests {
  let paths: AppletPaths
  var backups: URL { paths.sandbox.appending(components: "Backups", "automatic") }

  init() throws {
    paths = try temporaryComfortZonePaths()
  }

  /// Makes Comfort Zone's database in the sandbox with `write`.
  func makeDatabase(write: (Database) throws -> Void) throws {
    let database = try openFile(at: paths.sandbox.appending(component: "comfortzone.sqlite"))
    try database.write(write)
    try checkpointAndClose(database)
  }

  func insertPreset(_ db: Database, id: Int = 1, name: String = "Evening", deleted: Bool = false) throws {
    try Preset.insert {
      Preset(
        id: UUID(id),
        name: name,
        lightsMode: .dim,
        brightness: 40,
        createdAt: Date(timeIntervalSince1970: Double(id)),
        updatedAt: Date(timeIntervalSince1970: Double(id)),
        deletedAt: deleted ? Date(timeIntervalSince1970: 60) : nil
      )
    }
    .execute(db)
  }

  func insertFavorite(_ db: Database, id: Int = 1, zone: String = "Upstairs", deleted: Bool = false) throws {
    try FavoriteZone.insert {
      FavoriteZone(
        id: UUID(id),
        homeName: "Home",
        zoneName: zone,
        createdAt: Date(timeIntervalSince1970: Double(id)),
        updatedAt: Date(timeIntervalSince1970: Double(id)),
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

  /// Seven backups with rows, of 20 to 26 December.
  func makeSevenBackupsWithRows() throws {
    try makeBackups(
      "2026-12-20.sqlite",
      "2026-12-21.sqlite",
      "2026-12-22.sqlite",
      "2026-12-23.sqlite",
      "2026-12-24.sqlite",
      "2026-12-25.sqlite",
      "2026-12-26.sqlite"
    )
  }

  /// The names in the folder of the automatic backups, sorted.
  func backupNames() throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: backups.path(percentEncoded: false)).sorted()
  }

  /// The text of a file from ``makeBackups(_:)``.
  func text(of name: String) throws -> String {
    try String(contentsOf: backups.appending(component: name), encoding: .utf8)
  }

  /// Every preset and favorite in `database`, deleted ones too, in id order.
  func rows(in database: any DatabaseReader) throws -> Rows {
    try database.read { db in
      Rows(
        presets: try Preset.order(by: \.id).fetchAll(db),
        favorites: try FavoriteZone.order(by: \.id).fetchAll(db)
      )
    }
  }

  /// Every preset and favorite in the backup `name`.
  func rows(inBackup name: String) throws -> Rows {
    let database = try DatabaseQueue(path: backups.appending(component: name).path(percentEncoded: false))
    defer { try? database.close() }
    return try rows(in: database)
  }

  struct Rows: Equatable {
    var presets: [Preset]
    var favorites: [FavoriteZone]
  }

  func date(_ text: String) throws -> Date {
    try Date.utc(text)
  }

  @Test func theFirstOpenOfADayWritesABackup() throws {
    try makeDatabase { try insertPreset($0) }

    let opened = openComfortZone(paths: paths)

    #expect(opened.status == .open)
    #expect(try backupNames() == ["2026-12-27.sqlite"])
    let migrations = try DatabaseQueue(
      path: backups.appending(component: "2026-12-27.sqlite").path(percentEncoded: false)
    )
    .read { try String.fetchAll($0, sql: #"SELECT "identifier" FROM "grdb_migrations""#) }
    #expect(migrations == ["v1: create presets and favoriteZones"])
  }

  @Test func aSecondOpenThatDayWritesNone() throws {
    try makeDatabase { try insertPreset($0) }
    let first = try #require(openComfortZone(paths: paths).database)
    try first.write { try insertPreset($0, id: 2, name: "Morning") }

    let opened = openComfortZone(paths: paths, now: try date("2026-12-28T07:59:59.000"))

    #expect(opened.status == .open)
    #expect(try opened.database?.read { try Preset.all.fetchCount($0) } == 2)
    #expect(try backupNames() == ["2026-12-27.sqlite"])
    #expect(try rows(inBackup: "2026-12-27.sqlite").presets.map(\.name) == ["Evening"])
  }

  @Test func theNextDayWritesANewBackup() throws {
    try makeDatabase { try insertPreset($0) }
    _ = openComfortZone(paths: paths)

    _ = openComfortZone(paths: paths, now: try date("2026-12-28T08:00:00.000"))

    #expect(try backupNames() == ["2026-12-27.sqlite", "2026-12-28.sqlite"])
  }

  @Test func theEighthDayReplacesTheOldest() throws {
    try makeDatabase { try insertPreset($0) }
    try makeBackups(
      "2026-12-20.sqlite",
      "2026-12-21-empty.sqlite",
      "2026-12-22.sqlite",
      "2026-12-23.sqlite",
      "2026-12-24.sqlite",
      "2026-12-25.sqlite",
      "2026-12-26.sqlite"
    )

    _ = openComfortZone(paths: paths)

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
    #expect(try rows(inBackup: "2026-12-27.sqlite").presets.map(\.name) == ["Evening"])
  }

  @Test func noRowsNeverReplacesABackupWithRows() throws {
    try makeDatabase { _ in }
    try makeSevenBackupsWithRows()

    let opened = openComfortZone(paths: paths)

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

  @Test func noRowsReplacesAnEmptyBackup() throws {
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

    _ = openComfortZone(paths: paths)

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
    #expect(try rows(inBackup: "2026-12-27-empty.sqlite") == Rows(presets: [], favorites: []))
  }

  @Test func noRowsWithFewerThanSevenBackupsWritesAnEmptyBackup() throws {
    try makeDatabase { _ in }
    try makeBackups("2026-12-26.sqlite")

    _ = openComfortZone(paths: paths)

    #expect(try backupNames() == ["2026-12-26.sqlite", "2026-12-27-empty.sqlite"])
  }

  @Test func aFavoriteAloneCountsAsRows() throws {
    try makeDatabase { try insertFavorite($0) }
    try makeSevenBackupsWithRows()

    _ = openComfortZone(paths: paths)

    #expect(try backupNames().last == "2026-12-27.sqlite")
    #expect(try !backupNames().contains("2026-12-20.sqlite"))
    #expect(try rows(inBackup: "2026-12-27.sqlite").favorites.map(\.zoneName) == ["Upstairs"])
  }

  @Test func deletedPresetsCountAsRows() throws {
    try makeDatabase { try insertPreset($0, deleted: true) }
    try makeSevenBackupsWithRows()

    _ = openComfortZone(paths: paths)

    #expect(try backupNames().last == "2026-12-27.sqlite")
    #expect(try !backupNames().contains("2026-12-20.sqlite"))
    #expect(try rows(inBackup: "2026-12-27.sqlite").presets.map(\.name) == ["Evening"])
  }

  @Test func deletedFavoritesCountAsRows() throws {
    try makeDatabase { try insertFavorite($0, deleted: true) }

    _ = openComfortZone(paths: paths)

    #expect(try backupNames() == ["2026-12-27.sqlite"])
  }

  @Test func otherFilesAreNeverReplaced() throws {
    try makeDatabase { try insertPreset($0) }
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

    _ = openComfortZone(paths: paths)
    _ = openComfortZone(paths: paths, now: try date("2026-12-28T08:00:00.000"))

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
      try insertPreset(db, id: 1, name: "Evening")
      try insertPreset(db, id: 2, name: "Morning", deleted: true)
      try insertFavorite(db, id: 3, zone: "Upstairs")
      try insertFavorite(db, id: 4, zone: "Basement", deleted: true)
    }

    let opened = openComfortZone(paths: paths)

    let live = try rows(in: try #require(opened.database))
    #expect(live.presets.count == 2)
    #expect(live.favorites.count == 2)
    #expect(try rows(inBackup: "2026-12-27.sqlite") == live)
  }

  @Test func aFailedCopyKeepsTheOlderBackups() throws {
    try makeDatabase { try insertPreset($0) }
    try makeSevenBackupsWithRows()

    let opened = openComfortZone(paths: paths, files: filesWhereMovesFail(paths: paths))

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

  @Test func aFailedFirstCopyWritesNoBackup() throws {
    try makeDatabase { try insertPreset($0) }

    let opened = openComfortZone(paths: paths, files: filesWhereMovesFail(paths: paths))

    #expect(opened.status == .open)
    #expect(try backupNames() == ["partial.sqlite"])
  }

  @Test func aDatabaseThatDidNotOpenGetsNoBackup() throws {
    let damaged = Data("This is not a database.".utf8)
    try damaged.write(to: paths.sandbox.appending(component: "comfortzone.sqlite"))

    let opened = openComfortZone(paths: paths)

    #expect(opened.status == .unavailable)
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: paths.sandbox.path(percentEncoded: false)) == [
        "comfortzone.sqlite"
      ]
    )
  }

  @Test(arguments: [
    ("2026-12-28T07:59:59.999", "2026-12-27"),
    ("2026-12-28T08:00:00.000", "2026-12-28"),
  ])
  func theDayIsInTheDevicesTimeZone(now: String, day: String) throws {
    #expect(ComfortZoneBackups.day(of: try date(now), timeZone: TestDevice.timeZone) == day)
  }
}
