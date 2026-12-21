import Dependencies
import Foundation
import OrchardTestSupport
import SQLiteData
import Testing

@testable import CounterApplet

@Suite struct CounterMigrationTests {
  /// The rows of the version 1 fixture: one normal, one negative, one at the
  /// largest number and one deleted.
  func versionOneRows() throws -> [Counter] {
    [
      Counter(
        id: UUID(1),
        title: "Coffee",
        count: 3,
        position: 1,
        createdAt: try .utc("2026-12-01T08:00:00.000"),
        updatedAt: try .utc("2026-12-02T09:30:00.250"),
        deletedAt: nil
      ),
      Counter(
        id: UUID(2),
        title: "Degrees outside",
        count: -12,
        position: 2,
        createdAt: try .utc("2026-12-01T08:01:00.000"),
        updatedAt: try .utc("2026-12-03T07:15:00.000"),
        deletedAt: nil
      ),
      Counter(
        id: UUID(3),
        title: "Largest",
        count: Int.max,
        position: 2.5,
        createdAt: try .utc("2026-12-01T08:02:00.000"),
        updatedAt: try .utc("2026-12-01T08:02:00.000"),
        deletedAt: nil
      ),
      Counter(
        id: UUID(4),
        title: "Deleted",
        count: 7,
        position: 3,
        createdAt: try .utc("2026-12-01T08:03:00.000"),
        updatedAt: try .utc("2026-12-04T10:00:00.000"),
        deletedAt: try .utc("2026-12-04T10:00:00.000")
      ),
    ]
  }

  /// Makes the version 1 fixture in `sandbox`. Only record mode calls it.
  ///
  /// After the checkpoint, the database file holds every row. Apple's SQLite
  /// keeps an empty `-wal` file and the `-shm` index beside it, which hold no
  /// data. So the database is made in a folder of its own, and only its file
  /// goes in the fixture.
  func recordVersionOne(in sandbox: URL) throws {
    let folder = try temporaryFolder()
    let database = try openFile(at: folder.appending(component: CounterDatabase.path))
    let rows = try versionOneRows()
    try database.write { db in
      try Counter.insert { rows }.execute(db)
    }
    try checkpointAndClose(database)
    try FileManager.default.copyItem(
      at: folder.appending(component: CounterDatabase.path),
      to: sandbox.appending(component: CounterDatabase.path)
    )
  }

  @Test func versionOneFixtureKeepsItsRows() throws {
    let sandbox = try Fixtures().copy(
      applet: "counter",
      version: 1,
      to: temporaryFolder().appending(component: "counter", directoryHint: .isDirectory),
      record: recordVersionOne(in:)
    )

    let database = try openFile(at: sandbox.appending(component: CounterDatabase.path))

    let rows = try database.read { try Counter.order(by: \.position).fetchAll($0) }
    #expect(rows == (try versionOneRows()))
    let deleted = try database.read { db in
      try #sql(
        #"""
        SELECT "deletedAt" FROM "counters" WHERE "id" = '00000000-0000-0000-0000-000000000004'
        """#,
        as: String?.self
      )
      .fetchOne(db)
    }
    #expect(deleted == "2026-12-04 10:00:00.000")
  }
}
