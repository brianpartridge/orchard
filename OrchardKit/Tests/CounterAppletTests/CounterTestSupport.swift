import ComposableArchitecture
import Foundation
@_spi(AppletHost) import Platform
import SQLiteData

@testable import CounterApplet

/// Counter's own key-value store, as the shell gives it, in a new temporary suite.
func counterKeyValueStore() -> KeyValueStore {
  withDependencies {
    $0.scope(to: "counter")
  } operation: {
    @Dependency(\.keyValueStore) var store
    return store
  }
}

/// The files of `paths`, except that every move fails, so every backup fails.
func filesWhereMovesFail(paths: AppletPaths) -> AppletFiles {
  let live = AppletFiles.live(paths: paths)
  return AppletFiles(
    read: { try live.read($0) },
    write: { try live.write($0, to: $1) },
    move: { _, _ in throw POSIXError(.EIO) },
    list: { try live.list($0) },
    moveAside: { try live.moveAside($0, reason: $1) },
    url: { try live.url(for: $0) }
  )
}

extension CounterSyncClient {
  /// A client with an engine, whose streams have ended, with no open question,
  /// and whose other endpoints do nothing. A test sets what it needs.
  static let runningWithNothingToDo = CounterSyncClient(
    engineStatus: { .created },
    isSynchronizing: { .finished },
    isQuotaExceeded: { .finished },
    syncChanges: {},
    accountQuestions: { .finished },
    openQuestion: { nil },
    closeQuestion: {},
    removeLocalData: {},
    stop: {}
  )
}

extension CloudAccountClient {
  /// A build with CloudKit and an account. Nothing here reaches CloudKit.
  static let withCloudKit = CloudAccountClient(
    isEnabledInThisBuild: { true },
    status: { _ in .available },
    changes: { .finished }
  )
}

/// A suite that tests Counter's screens on an in-memory database. It gets
/// rows to seed, a root store and a way to read every row back.
protocol CounterScreenTests {
  /// When the seeded counters were made.
  var created: Date { get }
  /// The time that the store sees.
  var now: Date { get }
  /// A database with Counter's migrations, from `migratedDatabase()`.
  var database: DatabaseQueue { get }
}

extension CounterScreenTests {
  func seed(_ counters: Counter...) throws {
    try database.write { db in
      try Counter.insert { counters }.execute(db)
    }
  }

  func counter(
    _ id: Int,
    _ title: String,
    count: Int = 0,
    position: Double,
    deletedAt: Date? = nil
  ) -> Counter {
    Counter(
      id: UUID(id),
      title: title,
      count: count,
      position: position,
      createdAt: created,
      updatedAt: created,
      deletedAt: deletedAt
    )
  }

  /// A root store with incrementing ids and the time ``now``.
  ///
  /// - Parameters:
  ///   - databaseStatus: Whether Counter's database opened. By default, `.open`.
  ///   - database: The database of the store. By default, ``database``.
  ///   - edit: The sheet that is open at the start.
  ///   - reportUnrecognizedLink: Runs each time the shell would show "Link not recognized".
  @MainActor
  func makeStore(
    databaseStatus: CounterDatabaseStatus = .open,
    database: (any DatabaseWriter)? = nil,
    edit: EditFeature.State? = nil,
    reportUnrecognizedLink: @escaping @Sendable () -> Void = {}
  ) -> TestStoreOf<RootFeature> {
    let database = database ?? self.database
    return withDependencies {
      $0.defaultDatabase = database
    } operation: {
      var state = RootFeature.State(databaseStatus: databaseStatus)
      state.edit = edit
      return TestStore(initialState: state) {
        RootFeature()
      } withDependencies: { [now] in
        $0.defaultDatabase = database
        $0.uuid = .incrementing
        $0.date.now = now
        $0.appletContext.reportUnrecognizedLink = reportUnrecognizedLink
      }
    }
  }

  /// Every row, deleted ones too, in position order.
  func all() throws -> [Counter] {
    try database.read { try Counter.order(by: \.position).fetchAll($0) }
  }
}

/// An in-memory database with Counter's migrations, for tests of queries.
func migratedDatabase() throws -> DatabaseQueue {
  let database = try DatabaseQueue(configuration: CounterDatabase.configuration)
  try CounterMigrations.migrator.migrate(database)
  return database
}

/// Counter's folders in a new temporary folder, with the sandbox made.
@MainActor
func temporaryCounterPaths() throws -> AppletPaths {
  // A space, as in the real "Application Support", so paths and URIs must encode it.
  let root = try temporaryFolder()
  let paths = AppletPaths(
    id: CounterApplet.manifest.id,
    roots: StorageRoots(
      applicationSupport: root.appending(component: "Application Support", directoryHint: .isDirectory),
      caches: root.appending(component: "Caches", directoryHint: .isDirectory),
      temporary: root.appending(component: "tmp", directoryHint: .isDirectory)
    )
  )
  try FileManager.default.createDirectory(at: paths.sandbox, withIntermediateDirectories: true)
  return paths
}

/// The device in tests of opening Counter. Its day is 27 December 2026 in Los
/// Angeles, which is already 28 December in UTC.
enum TestDevice {
  static let now = Date(timeIntervalSince1970: 1_798_426_800)  // 2026-12-28T03:00:00Z
  /// With GMT instead, `theDayIsInTheDevicesTimeZone()` fails.
  static let timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .gmt
}

/// Runs Counter's `prepareDependencies(_:)` in a scope like the shell's, and
/// returns what it set.
///
/// The context is live, because in a test context SQLiteData's
/// `defaultDatabase(path:)` ignores the path. It reads the context of the
/// scope around the call, so the shell's part is a scope of its own.
///
/// - Parameters:
///   - paths: Counter's folders. The files are in its sandbox, unless `files` is set.
///   - files: The files that Counter gets instead.
///   - now: The time on the device, in ``TestDevice``'s time zone.
@MainActor
func openCounter(
  paths: AppletPaths,
  files: AppletFiles? = nil,
  now: Date = TestDevice.now
) -> (status: CounterDatabaseStatus, database: (any DatabaseWriter)?) {
  withDependencies {
    $0.context = .live
    $0.appletFiles = files ?? .live(paths: paths)
    $0.date.now = now
    $0.timeZone = TestDevice.timeZone
  } operation: {
    withDependencies {
      CounterApplet.prepareDependencies(&$0)
    } operation: {
      @Dependency(\.counterDatabaseStatus) var status
      @Dependency(\.defaultDatabase) var database
      return (status, status == .open ? database : nil)
    }
  }
}

/// A new, empty folder for one test.
func temporaryFolder() throws -> URL {
  let folder = URL.temporaryDirectory.appending(
    component: "CounterTests-\(UUID().uuidString)",
    directoryHint: .isDirectory
  )
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  return folder
}

/// Opens the file at `url` as Counter does.
///
/// In a test context, SQLiteData's `defaultDatabase(path:)` makes a temporary
/// database and ignores the path. These tests are about the file, so the
/// context is live.
func openFile(at url: URL) throws -> any DatabaseWriter {
  try withDependencies {
    $0.context = .live
  } operation: {
    try CounterDatabase.open(at: url)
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
