import Dependencies
import Foundation
import OrchardTestSupport
import SQLiteData
import Testing

@testable import QuotesApplet

@Suite struct QuotesSchemaTests {
  @Test func followsCloudKitsRules() throws {
    let database = try migratedDatabase()

    #expect(try database.read { try schemaViolations(in: $0) } == [])
  }

  /// A new migration needs its own file in `ShippedSchemas`, and a merged one never changes.
  @Test func everyMigrationMakesItsShippedSchema() throws {
    let problems = try shippedSchemaProblems(
      [.quotesV1, .quotesV2],
      migrator: QuotesMigrations.migrator,
      configuration: QuotesDatabase.configuration
    )

    #expect(problems == [])
  }

  @Test func hasTheColumnsOfTheSpec() throws {
    let database = try migratedDatabase()

    let columns = try database.read { db in
      try #sql(#"SELECT "name" FROM pragma_table_info('deliveries') ORDER BY "cid""#, as: String.self)
        .fetchAll(db)
    }
    #expect(columns == ["id", "date", "quoteID", "scheduledAt", "openedAt", "isFavorite"])
    let favoriteColumns = try database.read { db in
      try #sql(#"SELECT "name" FROM pragma_table_info('favorites') ORDER BY "cid""#, as: String.self)
        .fetchAll(db)
    }
    #expect(favoriteColumns == ["id", "quoteID", "date", "createdAt", "updatedAt", "deletedAt"])
  }

  @Test func aDeliveryWithNoIDGetsALowerCaseUUID() throws {
    let database = try migratedDatabase()

    try withDependencies {
      $0.uuid = .constant(try #require(UUID(uuidString: "DEADBEEF-0000-4000-8000-00000000000A")))
    } operation: {
      try database.write { db in
        try #sql(#"INSERT INTO "deliveries" ("date") VALUES ('2026-12-11')"#).execute(db)
      }
    }

    let rows = try database.read { db in
      try #sql(#"SELECT "id" || ' ' || "date" FROM "deliveries""#, as: String.self).fetchAll(db)
    }
    #expect(rows == ["deadbeef-0000-4000-8000-00000000000a 2026-12-11"])
  }
}
