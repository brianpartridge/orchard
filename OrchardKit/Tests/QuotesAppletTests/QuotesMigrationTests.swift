import Dependencies
import Foundation
import OrchardTestSupport
import SQLiteData
import Testing

@testable import QuotesApplet

@Suite struct QuotesMigrationTests {
  /// The rows of the version 1 fixture: a past day that was opened and is a
  /// favourite, a past day that was never opened, today, and a future day
  /// that is only scheduled.
  func versionOneRows() throws -> [Delivery] {
    [
      Delivery(
        id: UUID(1),
        date: "2026-12-09",
        quoteID: "austen-persuasion-01",
        scheduledAt: try .utc("2026-12-09T08:00:00.000"),
        openedAt: try .utc("2026-12-09T08:04:12.250"),
        isFavorite: true
      ),
      Delivery(
        id: UUID(2),
        date: "2026-12-10",
        quoteID: "dickens-two-cities-01",
        scheduledAt: try .utc("2026-12-10T08:00:00.000"),
        openedAt: nil,
        isFavorite: false
      ),
      Delivery(
        id: UUID(3),
        date: "2026-12-11",
        quoteID: "eliot-middlemarch-02",
        scheduledAt: try .utc("2026-12-11T07:30:00.000"),
        openedAt: try .utc("2026-12-11T07:31:00.000"),
        isFavorite: false
      ),
      Delivery(
        id: UUID(4),
        date: "2026-12-12",
        quoteID: "thoreau-walden-03",
        scheduledAt: try .utc("2026-12-12T07:30:00.000"),
        openedAt: nil,
        isFavorite: false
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
    let database = try openFile(at: folder.appending(component: QuotesDatabase.path))
    let rows = try versionOneRows()
    try database.write { db in
      try Delivery.insert { rows }.execute(db)
    }
    try checkpointAndClose(database)
    try FileManager.default.copyItem(
      at: folder.appending(component: QuotesDatabase.path),
      to: sandbox.appending(component: QuotesDatabase.path)
    )
  }

  @Test func versionOneFixtureKeepsItsRows() throws {
    let sandbox = try Fixtures().copy(
      applet: "quotes",
      version: 1,
      to: temporaryFolder().appending(component: "quotes", directoryHint: .isDirectory),
      record: recordVersionOne(in:)
    )

    let database = try openFile(at: sandbox.appending(component: QuotesDatabase.path))

    let rows = try database.read { try Delivery.order(by: \.date).fetchAll($0) }
    #expect(rows == (try versionOneRows()))
    let stored = try database.read { db in
      try #sql(
        #"""
        SELECT "date" || ' ' || "openedAt" || ' ' || "isFavorite" FROM "deliveries"
        WHERE "id" = '00000000-0000-0000-0000-000000000001'
        """#,
        as: String.self
      )
      .fetchOne(db)
    }
    #expect(stored == "2026-12-09 2026-12-09 08:04:12.250 1")
  }
}
