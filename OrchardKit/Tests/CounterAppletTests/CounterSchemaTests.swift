import Dependencies
import Foundation
import OrchardTestSupport
import SQLiteData
import Testing

@testable import CounterApplet

@Suite struct CounterSchemaTests {
  @Test func followsCloudKitsRules() throws {
    let database = try migratedDatabase()

    #expect(try database.read { try schemaViolations(in: $0) } == [])
  }

  /// A new migration needs its own file in `ShippedSchemas`, and a merged one never changes.
  @Test func everyMigrationMakesItsShippedSchema() throws {
    let problems = try shippedSchemaProblems(
      [.counterV1],
      migrator: CounterMigrations.migrator,
      configuration: CounterDatabase.configuration
    )

    #expect(problems == [])
  }

  @Test func hasTheColumnsOfTheSpec() throws {
    let database = try migratedDatabase()

    let columns = try database.read { db in
      try #sql(#"SELECT "name" FROM pragma_table_info('counters') ORDER BY "cid""#, as: String.self).fetchAll(
        db
      )
    }
    #expect(columns == ["id", "title", "count", "position", "createdAt", "updatedAt", "deletedAt"])
  }

  @Test func aCounterWithNoIDGetsALowerCaseUUID() throws {
    let database = try migratedDatabase()

    try withDependencies {
      $0.uuid = .constant(try #require(UUID(uuidString: "DEADBEEF-0000-4000-8000-00000000000A")))
    } operation: {
      try database.write { db in
        try #sql(#"INSERT INTO "counters" ("title") VALUES ('Coffee')"#).execute(db)
      }
    }
    try withDependencies {
      $0.uuid = .constant(try #require(UUID(uuidString: "DEADBEEF-0000-4000-8000-00000000000B")))
    } operation: {
      try database.write { db in
        try #sql(#"INSERT INTO "counters" ("id", "title") VALUES (NULL, 'Tea')"#).execute(db)
      }
    }

    let rows = try database.read { db in
      try #sql(#"SELECT "id" || ' ' || "title" FROM "counters" ORDER BY "title""#, as: String.self).fetchAll(
        db
      )
    }
    #expect(
      rows == ["deadbeef-0000-4000-8000-00000000000a Coffee", "deadbeef-0000-4000-8000-00000000000b Tea"]
    )
  }
}
