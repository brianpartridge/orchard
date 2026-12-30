import AppletKit
import Dependencies
import Foundation
import Platform
import SQLiteData
import Testing

@testable import CounterApplet

/// Counter opens `counter.sqlite` in its sandbox directory, and leaves a file
/// that it cannot trust as it is.
@MainActor
@Suite struct CounterOpeningTests {
  /// How the files of a database are left. Apple's SQLite keeps the `-wal`
  /// and `-shm` files after it closes a database. A copy, such as a restore,
  /// can have the database file alone.
  enum Layout: CaseIterable {
    case withWAL
    case fileAlone

    var names: [String] {
      switch self {
      case .withWAL: ["counter.sqlite", "counter.sqlite-shm", "counter.sqlite-wal"]
      case .fileAlone: ["counter.sqlite"]
      }
    }
  }

  let paths: AppletPaths
  var file: URL { paths.sandbox.appending(component: "counter.sqlite") }

  init() throws {
    paths = try temporaryCounterPaths()
  }

  func openCounter(files: AppletFiles? = nil) -> (
    status: CounterDatabaseStatus, database: (any DatabaseWriter)?
  ) {
    CounterAppletTests.openCounter(paths: paths, files: files)
  }

  /// Makes Counter's database in a folder of its own with `write`, and puts
  /// its files in the sandbox as `layout` says.
  func makeFile(_ layout: Layout, write: (Database) throws -> Void) throws {
    let folder = try temporaryFolder()
    let database = try openFile(at: folder.appending(component: "counter.sqlite"))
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

  @Test func theFileIsInTheSandboxAndOpensWithCounter() throws {
    let opened = openCounter()

    #expect(opened.status == .open)
    #expect(opened.database?.path == file.path(percentEncoded: false))
    #expect(try sandboxFiles().contains("counter.sqlite"))
  }

  @Test(arguments: Layout.allCases)
  func anExistingFileOpensWithItsRows(layout: Layout) throws {
    try makeFile(layout) { db in
      try #sql(
        #"INSERT INTO "counters" ("id", "title") VALUES ('00000000-0000-0000-0000-000000000001', 'Coffee')"#
      )
      .execute(db)
    }

    let opened = openCounter()

    #expect(opened.status == .open)
    let titles = try opened.database?.read { try Counter.listed.fetchAll($0).map(\.title) }
    #expect(titles == ["Coffee"])
  }

  @Test(arguments: Layout.allCases)
  func anUnknownMigrationLeavesTheFileUnchanged(layout: Layout) throws {
    try makeFile(layout) { db in
      try #sql(
        #"INSERT INTO "counters" ("id", "title") VALUES ('00000000-0000-0000-0000-000000000001', 'Coffee')"#
      )
      .execute(db)
      try #sql(#"INSERT INTO "grdb_migrations" ("identifier") VALUES ('v2: from a PR build')"#).execute(db)
    }
    let before = try dataFiles()

    let opened = openCounter()

    #expect(opened.status == .unavailable)
    #expect(try dataFiles() == before)
    #expect(throws: CounterDatabaseError.unknownMigrations(["v2: from a PR build"])) {
      try openFile(at: file)
    }
    #expect(try dataFiles() == before)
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

  @Test func aDamagedFileStaysInPlace() throws {
    let damaged = Data("This is not a database.".utf8)
    try damaged.write(to: file)

    let opened = openCounter()

    #expect(opened.status == .unavailable)
    #expect(try Data(contentsOf: file) == damaged)
    #expect(try sandboxFiles() == ["counter.sqlite"])
    #expect(throws: CounterDatabaseError.damaged) { try openFile(at: file) }
  }

  @Test func aSandboxWithNoPathLeavesCounterClosed() throws {
    let opened = openCounter(
      files: AppletFiles(
        read: { _ in throw AppletFilesError.notScoped },
        write: { _, _ in throw AppletFilesError.notScoped },
        move: { _, _ in throw AppletFilesError.notScoped },
        list: { _ in throw AppletFilesError.notScoped },
        moveAside: { _, _ in throw AppletFilesError.notScoped },
        url: { _ in throw AppletFilesError.outsideSandbox("counter.sqlite") }
      )
    )

    #expect(opened.status == .unavailable)
    #expect(try sandboxFiles() == [])
  }
}
