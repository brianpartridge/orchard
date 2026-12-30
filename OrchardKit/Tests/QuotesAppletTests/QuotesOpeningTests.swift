import AppletKit
import Dependencies
import Foundation
import Platform
import SQLiteData
import Testing

@testable import QuotesApplet

/// Quotes opens `quotes.sqlite` in its sandbox directory, and leaves a file
/// that it cannot trust as it is.
@MainActor
@Suite struct QuotesOpeningTests {
  /// How the files of a database are left. Apple's SQLite keeps the `-wal`
  /// and `-shm` files after it closes a database. A copy, such as a restore,
  /// can have the database file alone.
  enum Layout: CaseIterable {
    case withWAL
    case fileAlone

    var names: [String] {
      switch self {
      case .withWAL: ["quotes.sqlite", "quotes.sqlite-shm", "quotes.sqlite-wal"]
      case .fileAlone: ["quotes.sqlite"]
      }
    }
  }

  let paths: AppletPaths
  var file: URL { paths.sandbox.appending(component: "quotes.sqlite") }

  init() throws {
    // A space, as in the real "Application Support", so paths and URIs must encode it.
    let root = try temporaryFolder()
    paths = AppletPaths(
      id: QuotesApplet.manifest.id,
      roots: StorageRoots(
        applicationSupport: root.appending(component: "Application Support", directoryHint: .isDirectory),
        caches: root.appending(component: "Caches", directoryHint: .isDirectory),
        temporary: root.appending(component: "tmp", directoryHint: .isDirectory)
      )
    )
    try FileManager.default.createDirectory(at: paths.sandbox, withIntermediateDirectories: true)
  }

  /// Runs Quotes' `prepareDependencies(_:)` in a scope like the shell's, and
  /// returns what it set.
  ///
  /// The context is live, because in a test context SQLiteData's
  /// `defaultDatabase(path:)` ignores the path. It reads the context of the
  /// scope around the call, so the shell's part is a scope of its own.
  func openQuotes(files: AppletFiles? = nil) -> (
    status: QuotesDatabaseStatus, database: (any DatabaseWriter)?
  ) {
    withDependencies {
      $0.context = .live
      $0.appletFiles = files ?? .live(paths: paths)
    } operation: {
      withDependencies {
        QuotesApplet.prepareDependencies(&$0)
      } operation: {
        @Dependency(\.quotesDatabaseStatus) var status
        @Dependency(\.defaultDatabase) var database
        return (status, status == .open ? database : nil)
      }
    }
  }

  /// Makes Quotes' database in a folder of its own with `write`, and puts
  /// its files in the sandbox as `layout` says.
  func makeFile(_ layout: Layout, write: (Database) throws -> Void) throws {
    let folder = try temporaryFolder()
    let database = try openFile(at: folder.appending(component: "quotes.sqlite"))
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

  @Test func theFileIsInTheSandboxAndOpensWithQuotes() throws {
    let opened = openQuotes()

    #expect(opened.status == .open)
    #expect(opened.database?.path == file.path(percentEncoded: false))
    #expect(try sandboxFiles().contains("quotes.sqlite"))
  }

  @Test(arguments: Layout.allCases)
  func anExistingFileOpensWithItsRows(layout: Layout) throws {
    try makeFile(layout) { db in
      try #sql(
        #"INSERT INTO "deliveries" ("id", "date") VALUES ('00000000-0000-0000-0000-000000000001', '2026-12-11')"#
      )
      .execute(db)
    }

    let opened = openQuotes()

    #expect(opened.status == .open)
    let dates = try opened.database?.read { try Delivery.all.fetchAll($0).map(\.date) }
    #expect(dates == ["2026-12-11"])
  }

  @Test(arguments: Layout.allCases)
  func anUnknownMigrationLeavesTheFileUnchanged(layout: Layout) throws {
    try makeFile(layout) { db in
      try #sql(
        #"INSERT INTO "deliveries" ("id", "date") VALUES ('00000000-0000-0000-0000-000000000001', '2026-12-11')"#
      )
      .execute(db)
      try #sql(#"INSERT INTO "grdb_migrations" ("identifier") VALUES ('v2: from a PR build')"#).execute(db)
    }
    let before = try dataFiles()

    let opened = openQuotes()

    #expect(opened.status == .unavailable)
    #expect(try dataFiles() == before)
    #expect(throws: QuotesDatabaseError.unknownMigrations(["v2: from a PR build"])) {
      try openFile(at: file)
    }
    #expect(try dataFiles() == before)
  }

  @Test func aDamagedFileStaysInPlace() throws {
    let damaged = Data("This is not a database.".utf8)
    try damaged.write(to: file)

    let opened = openQuotes()

    #expect(opened.status == .unavailable)
    #expect(try Data(contentsOf: file) == damaged)
    #expect(try sandboxFiles() == ["quotes.sqlite"])
    #expect(throws: QuotesDatabaseError.damaged) { try openFile(at: file) }
  }

  @Test func aSandboxWithNoPathLeavesQuotesClosed() throws {
    let opened = openQuotes(
      files: AppletFiles(
        read: { _ in throw AppletFilesError.notScoped },
        write: { _, _ in throw AppletFilesError.notScoped },
        move: { _, _ in throw AppletFilesError.notScoped },
        list: { _ in throw AppletFilesError.notScoped },
        moveAside: { _, _ in throw AppletFilesError.notScoped },
        url: { _ in throw AppletFilesError.outsideSandbox("quotes.sqlite") }
      )
    )

    #expect(opened.status == .unavailable)
    #expect(try sandboxFiles() == [])
  }
}
