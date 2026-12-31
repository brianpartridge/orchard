import Dependencies
import Foundation
import Platform
import SQLiteData

@testable import ComfortZoneApplet

/// An in-memory database with Comfort Zone's migrations, for tests of queries.
func migratedDatabase() throws -> DatabaseQueue {
  let database = try DatabaseQueue(configuration: ComfortZoneDatabase.configuration)
  try ComfortZoneMigrations.migrator.migrate(database)
  return database
}

/// Comfort Zone's folders in a new temporary folder, with the sandbox made.
@MainActor
func temporaryComfortZonePaths() throws -> AppletPaths {
  // A space, as in the real "Application Support", so paths and URIs must encode it.
  let root = try temporaryFolder()
  let paths = AppletPaths(
    id: ComfortZoneApplet.manifest.id,
    roots: StorageRoots(
      applicationSupport: root.appending(component: "Application Support", directoryHint: .isDirectory),
      caches: root.appending(component: "Caches", directoryHint: .isDirectory),
      temporary: root.appending(component: "tmp", directoryHint: .isDirectory)
    )
  )
  try FileManager.default.createDirectory(at: paths.sandbox, withIntermediateDirectories: true)
  return paths
}

/// Runs Comfort Zone's `prepareDependencies(_:)` in a scope like the shell's,
/// and returns what it set.
///
/// The context is live, because in a test context SQLiteData's
/// `defaultDatabase(path:)` ignores the path. It reads the context of the
/// scope around the call, so the shell's part is a scope of its own.
///
/// - Parameters:
///   - paths: Comfort Zone's folders. The files are in its sandbox, unless `files` is set.
///   - files: The files that Comfort Zone gets instead.
///   - statusBefore: The status before it opens. In a live context it is
///     `.unavailable`, so a test of a failure sets `.open` to see it change.
@MainActor
func openComfortZone(
  paths: AppletPaths,
  files: AppletFiles? = nil,
  statusBefore: ComfortZoneDatabaseStatus = .unavailable
) -> (status: ComfortZoneDatabaseStatus, database: (any DatabaseWriter)?) {
  withDependencies {
    $0.context = .live
    $0.appletFiles = files ?? .live(paths: paths)
    $0.comfortZoneDatabaseStatus = statusBefore
  } operation: {
    withDependencies {
      ComfortZoneApplet.prepareDependencies(&$0)
    } operation: {
      @Dependency(\.comfortZoneDatabaseStatus) var status
      @Dependency(\.defaultDatabase) var database
      return (status, status == .open ? database : nil)
    }
  }
}

/// A new, empty folder for one test.
func temporaryFolder() throws -> URL {
  let folder = URL.temporaryDirectory.appending(
    component: "ComfortZoneTests-\(UUID().uuidString)",
    directoryHint: .isDirectory
  )
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  return folder
}

/// Opens the file at `url` as Comfort Zone does.
///
/// In a test context, SQLiteData's `defaultDatabase(path:)` makes a temporary
/// database and ignores the path. These tests are about the file, so the
/// context is live.
func openFile(at url: URL) throws -> any DatabaseWriter {
  try withDependencies {
    $0.context = .live
  } operation: {
    try ComfortZoneDatabase.open(at: url)
  }
}

/// Writes every page to the database file and closes it, so the file alone
/// holds the data.
func checkpointAndClose(_ database: any DatabaseWriter) throws {
  _ = try database.writeWithoutTransaction { try $0.checkpoint(.truncate) }
  try (database as? DatabasePool)?.close()
}

extension Date {
  /// A date in UTC, such as `2026-12-01T08:00:00.000`, to the millisecond that the database keeps.
  static func utc(_ text: String) throws -> Date {
    try Date(text, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true))
  }
}
