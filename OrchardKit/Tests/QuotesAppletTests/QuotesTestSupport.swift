import Dependencies
import Foundation
@_spi(AppletHost) import Platform
import SQLiteData

@testable import QuotesApplet

/// Quotes' own key-value store, as the shell gives it, in a new temporary suite.
func quotesKeyValueStore() -> KeyValueStore {
  withDependencies {
    $0.scope(to: "quotes")
  } operation: {
    @Dependency(\.keyValueStore) var store
    return store
  }
}

/// An in-memory database with Quotes' migrations, for tests of queries.
func migratedDatabase() throws -> DatabaseQueue {
  let database = try DatabaseQueue(configuration: QuotesDatabase.configuration)
  try QuotesMigrations.migrator.migrate(database)
  return database
}

/// A new, empty folder for one test.
func temporaryFolder() throws -> URL {
  let folder = URL.temporaryDirectory.appending(
    component: "QuotesTests-\(UUID().uuidString)",
    directoryHint: .isDirectory
  )
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  return folder
}

/// Opens the file at `url` as Quotes does.
///
/// In a test context, SQLiteData's `defaultDatabase(path:)` makes a temporary
/// database and ignores the path. These tests are about the file, so the
/// context is live.
func openFile(at url: URL) throws -> any DatabaseWriter {
  try withDependencies {
    $0.context = .live
  } operation: {
    try QuotesDatabase.open(at: url)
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
