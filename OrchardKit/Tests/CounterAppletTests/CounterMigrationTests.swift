import Dependencies
import Foundation
import OrchardTestSupport
import SQLiteData
import Testing

@testable import CounterApplet

@Suite struct CounterMigrationTests {
  /// The rows of the version 1 schema: one normal, one negative, one at the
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

  @Test func versionOneKeepsItsRows() throws {
    let file = try temporaryFolder().appending(component: CounterDatabase.path)
    try ShippedSchema.counterV1.write(to: file, configuration: CounterDatabase.configuration)

    let database = try openFile(at: file)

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
