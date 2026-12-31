import AppletKit
import Dependencies
import Foundation
import Platform
import SQLiteData
import Testing

@testable import ComfortZoneApplet

/// Comfort Zone opens `comfortzone.sqlite` in its sandbox directory, and
/// leaves a file that it cannot trust as it is.
@MainActor
@Suite struct ComfortZoneOpeningTests {
  /// How the files of a database are left. Apple's SQLite keeps the `-wal`
  /// and `-shm` files after it closes a database. A copy, such as a restore,
  /// can have the database file alone.
  enum Layout: CaseIterable {
    case withWAL
    case fileAlone

    var names: [String] {
      switch self {
      case .withWAL: ["comfortzone.sqlite", "comfortzone.sqlite-shm", "comfortzone.sqlite-wal"]
      case .fileAlone: ["comfortzone.sqlite"]
      }
    }
  }

  let paths: AppletPaths
  var file: URL { paths.sandbox.appending(component: "comfortzone.sqlite") }

  init() throws {
    paths = try temporaryComfortZonePaths()
  }

  /// Makes Comfort Zone's database in a folder of its own with `write`, and
  /// puts its files in the sandbox as `layout` says.
  func makeFile(_ layout: Layout, write: (Database) throws -> Void) throws {
    let folder = try temporaryFolder()
    let database = try openFile(at: folder.appending(component: "comfortzone.sqlite"))
    try database.write(write)
    try checkpointAndClose(database)
    for name in layout.names {
      try FileManager.default.copyItem(
        at: folder.appending(component: name),
        to: paths.sandbox.appending(component: name)
      )
    }
  }

  func sandboxFiles() throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: paths.sandbox.path(percentEncoded: false)).sorted()
  }

  /// The contents of each file in the sandbox that holds data, by name. The
  /// `-shm` file is SQLite's shared index of the `-wal` file, which every
  /// connection uses, so it is left out.
  func dataFiles() throws -> [String: Data] {
    var files: [String: Data] = [:]
    for name in try sandboxFiles() where !name.hasSuffix("-shm") {
      files[name] = try Data(contentsOf: paths.sandbox.appending(component: name))
    }
    return files
  }

  @Test func aNewFileOpens() throws {
    let opened = openComfortZone(paths: paths)

    #expect(opened.status == .open)
    #expect(opened.database?.path == file.path(percentEncoded: false))
    #expect(try sandboxFiles().contains("comfortzone.sqlite"))
    let rows = try opened.database?.read { db in
      [try Preset.fetchCount(db), try FavoriteZone.fetchCount(db)]
    }
    #expect(rows == [0, 0])
  }

  @Test(arguments: Layout.allCases)
  func anExistingFileOpensWithItsRows(layout: Layout) throws {
    try makeFile(layout) { db in
      try #sql(
        #"INSERT INTO "presets" ("id", "name") VALUES ('00000000-0000-0000-0000-000000000001', 'Evening')"#
      )
      .execute(db)
    }

    let opened = openComfortZone(paths: paths)

    #expect(opened.status == .open)
    let names = try opened.database?.read { try Preset.listed.fetchAll($0).map(\.name) }
    #expect(names == ["Evening"])
  }

  @Test(arguments: Layout.allCases)
  func anUnknownMigrationStaysUnchanged(layout: Layout) throws {
    try makeFile(layout) { db in
      try #sql(
        #"INSERT INTO "presets" ("id", "name") VALUES ('00000000-0000-0000-0000-000000000001', 'Evening')"#
      )
      .execute(db)
      try #sql(#"INSERT INTO "grdb_migrations" ("identifier") VALUES ('v2: from a PR build')"#).execute(db)
    }
    let before = try dataFiles()

    let opened = openComfortZone(paths: paths)

    #expect(opened.status == .unavailable)
    #expect(try dataFiles() == before)
    #expect(throws: ComfortZoneDatabaseError.unknownMigrations(["v2: from a PR build"])) {
      try openFile(at: file)
    }
    #expect(try dataFiles() == before)
  }

  @Test func aDamagedFileStaysUnchanged() throws {
    let damaged = Data("This is not a database.".utf8)
    try damaged.write(to: file)

    let opened = openComfortZone(paths: paths)

    #expect(opened.status == .unavailable)
    #expect(try Data(contentsOf: file) == damaged)
    #expect(try sandboxFiles() == ["comfortzone.sqlite"])
    #expect(throws: ComfortZoneDatabaseError.damaged) { try openFile(at: file) }
  }

  @Test func aSandboxWithNoPathLeavesComfortZoneClosed() throws {
    let opened = openComfortZone(
      paths: paths,
      files: AppletFiles(
        read: { _ in throw AppletFilesError.notScoped },
        write: { _, _ in throw AppletFilesError.notScoped },
        move: { _, _ in throw AppletFilesError.notScoped },
        list: { _ in throw AppletFilesError.notScoped },
        moveAside: { _, _ in throw AppletFilesError.notScoped },
        url: { _ in throw AppletFilesError.outsideSandbox("comfortzone.sqlite") }
      ),
      statusBefore: .open
    )

    #expect(opened.status == .unavailable)
    #expect(try sandboxFiles() == [])
  }
}
