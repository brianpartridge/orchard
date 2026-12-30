import Dependencies
import Foundation
import Platform
import SQLiteData

/// Opens Quotes' database, `quotes.sqlite` in Quotes' sandbox directory, and
/// brings it to the current schema.
///
/// It writes nothing to a file that it cannot trust: a file that does not open
/// or fails SQLite's check, or one with a migration that this build does not
/// know. Before it runs a pending migration on a file with rows, it backs the
/// file up, and it does not migrate when the backup fails. Each migration runs
/// in its own transaction, so a failed one leaves the file as it was.
enum QuotesDatabase {
  /// The file's path in the sandbox directory.
  static let path = "quotes.sqlite"

  /// Opens and migrates the database at `url`.
  ///
  /// In a test context, SQLiteData's `defaultDatabase(path:)` ignores the
  /// path. A test of the file itself sets `\.context` to `.live`.
  ///
  /// - Parameter files: Quotes' sandbox, for ``QuotesBackups/beforeMigration``.
  static func open(at url: URL, files: AppletFiles) throws(QuotesDatabaseError) -> any DatabaseWriter {
    let migrator = QuotesMigrations.migrator
    let existing = try check(url, migrator: migrator)
    let database: any DatabaseWriter
    do {
      database = try defaultDatabase(path: url.path(percentEncoded: false), configuration: configuration)
    } catch {
      throw .damaged
    }
    // A migration is pending when the file lacks one that the migrator has.
    if let existing, existing.hasRows, !existing.applied.isSuperset(of: migrator.migrations) {
      do {
        try QuotesBackups.copy(database, to: QuotesBackups.beforeMigration, files: files)
      } catch {
        @Dependency(\.appletLogger) var logger
        logger.error("Could not back up before the migration: \(String(describing: error), privacy: .public)")
        throw .backupFailed
      }
    }
    do {
      try migrator.migrate(database)
    } catch {
      throw .migrationFailed
    }
    return database
  }

  /// Checks an existing file with a read-only connection, before anything
  /// opens it to write. A writable open is not safe here: GRDB writes to a
  /// file in WAL mode as it opens it.
  ///
  /// A read-only connection cannot make the `-wal` file that WAL mode needs.
  /// So when there is none, the file alone holds the whole database, and the
  /// check opens it as immutable.
  ///
  /// - Returns: What the file holds, or `nil` when there is no file yet.
  private static func check(
    _ url: URL,
    migrator: DatabaseMigrator
  ) throws(QuotesDatabaseError) -> ExistingFile? {
    guard (try? url.checkResourceIsReachable()) == true else { return nil }
    let wal = url.deletingLastPathComponent().appending(component: url.lastPathComponent + "-wal")
    let path =
      (try? wal.checkResourceIsReachable()) == true
      ? url.path(percentEncoded: false)
      : url.absoluteString + "?immutable=1"
    var readOnly = configuration
    readOnly.readonly = true
    let existing: ExistingFile
    do {
      let database = try DatabaseQueue(path: path, configuration: readOnly)
      defer { try? database.close() }
      existing = try database.read { db in
        // A file that is not a database fails at once. A damaged page fails here.
        guard try #sql("PRAGMA quick_check", as: String.self).fetchOne(db) == "ok" else {
          throw QuotesDatabaseError.damaged
        }
        return ExistingFile(applied: try migrator.appliedIdentifiers(db), hasRows: try hasRows(db))
      }
    } catch {
      throw .damaged
    }
    let unknown = existing.applied.subtracting(migrator.migrations)
    guard unknown.isEmpty else { throw .unknownMigrations(unknown.sorted()) }
    return existing
  }

  /// What the read-only check found in a file that exists.
  private struct ExistingFile {
    /// The identifiers of the migrations that the file has.
    var applied: Set<String>
    /// Whether a table of Quotes has a row, deleted ones included. Only such
    /// a file gets a backup before it migrates.
    var hasRows: Bool
  }

  /// Whether any table in `db` has a row. SQLite's tables and GRDB's
  /// `grdb_migrations` do not count.
  private static func hasRows(_ db: Database) throws -> Bool {
    let tables = try #sql(
      """
      SELECT "name" FROM "sqlite_master"
      WHERE "type" = 'table' AND substr("name", 1, 7) <> 'sqlite_' AND "name" <> 'grdb_migrations'
      """,
      as: String.self
    )
    .fetchAll(db)
    for table in tables {
      let sql = "SELECT EXISTS (SELECT 1 FROM \(table.quotedDatabaseIdentifier))"
      if try Bool.fetchOne(db, sql: sql) == true { return true }
    }
    return false
  }

  /// Every connection gets `uuid()`, the default of each `id` column.
  static var configuration: Configuration {
    var configuration = Configuration()
    configuration.prepareDatabase { db in
      db.add(function: $uuid)
    }
    return configuration
  }
}

/// Why Quotes could not open its database. In each case the file is unchanged.
enum QuotesDatabaseError: Error, Equatable {
  /// The sandbox directory gave no path for the file.
  case noPath
  /// The file is not a database, or SQLite's check found damage.
  case damaged
  /// The file has migrations that this build does not know, such as one from
  /// a PR build that never merged.
  case unknownMigrations([String])
  /// A migration is pending, and the backup before it failed, so nothing migrated.
  case backupFailed
  /// A migration failed and its transaction rolled back.
  case migrationFailed
}

/// Whether Quotes' database is open. When it is not, Quotes shows that the
/// data is safe, and nothing reads or writes the file.
enum QuotesDatabaseStatus: Equatable, Sendable {
  case open
  case unavailable
}

extension QuotesDatabaseStatus: DependencyKey {
  /// Quotes sets the real value when it opens. Until then nothing may use the file.
  static let liveValue = QuotesDatabaseStatus.unavailable
  /// Tests of a screen use an in-memory database, so the data is there.
  static let testValue = QuotesDatabaseStatus.open
}

extension DependencyValues {
  var quotesDatabaseStatus: QuotesDatabaseStatus {
    get { self[QuotesDatabaseStatus.self] }
    set { self[QuotesDatabaseStatus.self] = newValue }
  }
}

extension DependencyValues {
  /// Opens Quotes' database in the sandbox directory from `\.appletFiles`,
  /// and sets `\.defaultDatabase` and `\.quotesDatabaseStatus`. When it cannot
  /// open the file, it logs why, leaves the file in place and leaves
  /// `\.defaultDatabase` as it is.
  mutating func openQuotesDatabase() {
    do throws(QuotesDatabaseError) {
      let url: URL
      do {
        url = try appletFiles.url(for: QuotesDatabase.path)
      } catch {
        throw .noPath
      }
      defaultDatabase = try QuotesDatabase.open(at: url, files: appletFiles)
      quotesDatabaseStatus = .open
    } catch {
      appletLogger.error("Could not open the database: \(String(describing: error), privacy: .public)")
      quotesDatabaseStatus = .unavailable
    }
  }
}

/// A new id for a row inserted with none. SQLiteData stores a `UUID` as lower-case text.
@DatabaseFunction
nonisolated func uuid() -> UUID {
  @Dependency(\.uuid) var uuid
  return uuid()
}
