import Dependencies
import Foundation
import HomeKitClient
@_spi(AppletHost) import Platform
import SQLiteData

@testable import ComfortZoneApplet

/// The time of a move aside in tests: 12 December 2026, 08:10 UTC.
let movedAt = Date(timeIntervalSince1970: 1_797_063_000)

/// Comfort Zone's own key-value store, as the shell gives it, in a new
/// temporary suite. A value that does not decode moves aside at ``movedAt``.
func comfortZoneKeyValueStore() -> KeyValueStore {
  withDependencies {
    $0.date.now = movedAt
    $0.uuid = .incrementing
    $0.scope(to: "comfortzone")
  } operation: {
    @Dependency(\.keyValueStore) var store
    return store
  }
}

/// The home that the key-value store keeps, or `nil`.
func savedHomeID(in store: KeyValueStore) -> UUID? {
  store.value(forKey: "selection.v1", default: HomeSelectionJSON?.none)?.homeID
}

/// `selection.v1` as JSON, written here and not with the applet's type, so
/// a change of the stored format fails the tests.
struct HomeSelectionJSON: Codable, Equatable {
  var homeID: UUID
}

/// Invented homes, with fixed ids. Willow House has two zones, as a home
/// on the dashboard has.
enum TestHomes {
  static let willowID = UUID(1)
  static let alderID = UUID(2)
  static let rowanID = UUID(3)

  static func willow(isPrimary: Bool = false) -> Home {
    home(
      id: willowID,
      name: "Willow House",
      isPrimary: isPrimary,
      zones: [
        Zone(id: UUID(11), name: "Downstairs", roomIDs: []),
        Zone(id: UUID(12), name: "Upstairs", roomIDs: []),
      ]
    )
  }

  static func alder(isPrimary: Bool = false) -> Home {
    home(id: alderID, name: "Alder Cottage", isPrimary: isPrimary, zones: [])
  }

  static func rowan(isPrimary: Bool = false) -> Home {
    home(id: rowanID, name: "Rowan Cabin", isPrimary: isPrimary, zones: [])
  }

  private static func home(id: UUID, name: String, isPrimary: Bool, zones: [Zone]) -> Home {
    Home(
      id: id,
      name: name,
      isPrimary: isPrimary,
      currentUserName: nil,
      rooms: [],
      zones: zones,
      accessories: []
    )
  }
}

extension ComfortZoneSyncClient {
  /// A client with an engine, whose streams have ended, and whose other
  /// endpoints do nothing. A test sets what it needs.
  static let runningWithNothingToDo = ComfortZoneSyncClient(
    engineStatus: { .created },
    isSynchronizing: { .finished },
    isQuotaExceeded: { .finished },
    syncChanges: {},
    accountQuestions: { .finished },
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

/// An in-memory database with Comfort Zone's migrations, for tests of queries.
func migratedDatabase() throws -> DatabaseQueue {
  let database = try DatabaseQueue(configuration: ComfortZoneDatabase.configuration)
  try ComfortZoneMigrations.migrator.migrate(database)
  return database
}

extension FetchAll<Preset> {
  /// The presets of a test database that has none, as the root's dashboard
  /// lists them. A list compares by its rows, so this one reads nothing.
  static var noPresets: Self { .readingNothing }
}

extension FetchAll<FavoriteZone> {
  /// The stars of a test database that has none, as the root's dashboard
  /// lists them. A list compares by its rows, so this one reads nothing.
  static var noFavorites: Self { .readingNothing }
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

/// The device in tests of opening Comfort Zone. Its day is 27 December 2026
/// in Los Angeles, which is already 28 December in UTC.
enum TestDevice {
  static let now = Date(timeIntervalSince1970: 1_798_426_800)  // 2026-12-28T03:00:00Z
  /// With GMT instead, `theDayIsInTheDevicesTimeZone()` fails.
  static let timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .gmt
  /// Not Gregorian, so a day name that used the device's calendar would fail.
  static let calendar: Calendar = {
    var calendar = Calendar(identifier: .japanese)
    calendar.timeZone = timeZone
    return calendar
  }()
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
///   - now: The time on the device, in ``TestDevice``'s calendar and time zone.
@MainActor
func openComfortZone(
  paths: AppletPaths,
  files: AppletFiles? = nil,
  statusBefore: ComfortZoneDatabaseStatus = .unavailable,
  now: Date = TestDevice.now
) -> (status: ComfortZoneDatabaseStatus, database: (any DatabaseWriter)?) {
  withDependencies {
    $0.context = .live
    $0.appletFiles = files ?? .live(paths: paths)
    $0.comfortZoneDatabaseStatus = statusBefore
    $0.date.now = now
    $0.calendar = TestDevice.calendar
    $0.timeZone = TestDevice.timeZone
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
