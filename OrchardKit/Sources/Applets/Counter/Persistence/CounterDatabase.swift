import Dependencies
import Foundation
import Platform
import SQLiteData

/// Opens Counter's database, `counter.sqlite` in Counter's sandbox directory,
/// and brings it to the current schema.
///
/// It writes nothing to a file that it cannot trust: a file that does not open
/// or fails SQLite's check, or one with a migration that this build does not
/// know. Each migration runs in its own transaction, so a failed one leaves
/// the file as it was.
enum CounterDatabase {
  /// The file's path in the sandbox directory.
  static let path = "counter.sqlite"

  /// Opens and migrates the database at `url`.
  ///
  /// In a test context, SQLiteData's `defaultDatabase(path:)` ignores the
  /// path. A test of the file itself sets `\.context` to `.live`.
  static func open(at url: URL) throws(CounterDatabaseError) -> any DatabaseWriter {
    let migrator = CounterMigrations.migrator
    try check(url, migrator: migrator)
    let database: any DatabaseWriter
    do {
      database = try defaultDatabase(path: url.path(percentEncoded: false), configuration: configuration)
    } catch {
      throw .damaged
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
  private static func check(_ url: URL, migrator: DatabaseMigrator) throws(CounterDatabaseError) {
    guard (try? url.checkResourceIsReachable()) == true else { return }
    let wal = url.deletingLastPathComponent().appending(component: url.lastPathComponent + "-wal")
    let path =
      (try? wal.checkResourceIsReachable()) == true
      ? url.path(percentEncoded: false)
      : url.absoluteString + "?immutable=1"
    var readOnly = configuration
    readOnly.readonly = true
    let applied: Set<String>
    do {
      let database = try DatabaseQueue(path: path, configuration: readOnly)
      defer { try? database.close() }
      applied = try database.read { db in
        // A file that is not a database fails at once. A damaged page fails here.
        guard try #sql("PRAGMA quick_check", as: String.self).fetchOne(db) == "ok" else {
          throw CounterDatabaseError.damaged
        }
        return try migrator.appliedIdentifiers(db)
      }
    } catch {
      throw .damaged
    }
    let unknown = applied.subtracting(migrator.migrations)
    guard unknown.isEmpty else { throw .unknownMigrations(unknown.sorted()) }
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

/// Why Counter could not open its database. In each case the file is unchanged.
enum CounterDatabaseError: Error, Equatable {
  /// The sandbox directory gave no path for the file.
  case noPath
  /// The file is not a database, or SQLite's check found damage.
  case damaged
  /// The file has migrations that this build does not know, such as one from
  /// a PR build that never merged.
  case unknownMigrations([String])
  /// A migration failed and its transaction rolled back.
  case migrationFailed
}

/// Whether Counter's database is open. When it is not, Counter shows that the
/// data is safe, and nothing reads or writes the file.
enum CounterDatabaseStatus: Equatable, Sendable {
  case open
  case unavailable
}

extension CounterDatabaseStatus: DependencyKey {
  /// Counter sets the real value when it opens. Until then nothing may use the file.
  static let liveValue = CounterDatabaseStatus.unavailable
  /// Tests of a screen use an in-memory database, so the data is there.
  static let testValue = CounterDatabaseStatus.open
}

extension DependencyValues {
  var counterDatabaseStatus: CounterDatabaseStatus {
    get { self[CounterDatabaseStatus.self] }
    set { self[CounterDatabaseStatus.self] = newValue }
  }
}

extension DependencyValues {
  /// Opens Counter's database in the sandbox directory from `\.appletFiles`,
  /// and sets `\.defaultDatabase` and `\.counterDatabaseStatus`. When it cannot
  /// open the file, it logs why, leaves the file in place and leaves
  /// `\.defaultDatabase` as it is.
  mutating func openCounterDatabase() {
    do throws(CounterDatabaseError) {
      let url: URL
      do {
        url = try appletFiles.url(for: CounterDatabase.path)
      } catch {
        throw .noPath
      }
      defaultDatabase = try CounterDatabase.open(at: url)
      counterDatabaseStatus = .open
    } catch {
      appletLogger.error("Could not open the database: \(String(describing: error), privacy: .public)")
      counterDatabaseStatus = .unavailable
    }
  }
}

/// A new id for a row inserted with none. SQLiteData stores a `UUID` as lower-case text.
@DatabaseFunction
nonisolated func uuid() -> UUID {
  @Dependency(\.uuid) var uuid
  return uuid()
}
