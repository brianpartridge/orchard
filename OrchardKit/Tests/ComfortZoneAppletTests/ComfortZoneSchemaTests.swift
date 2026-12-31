import Dependencies
import Foundation
import OrchardTestSupport
import SQLiteData
import Testing

@testable import ComfortZoneApplet

@Suite struct ComfortZoneSchemaTests {
  @Test func followsCloudKitsRules() throws {
    let database = try migratedDatabase()

    #expect(try database.read { try schemaViolations(in: $0) } == [])
  }

  /// A new migration needs its own file in `ShippedSchemas`, and a merged one never changes.
  @Test func everyMigrationMakesItsShippedSchema() throws {
    let problems = try shippedSchemaProblems(
      [.comfortZoneV1],
      migrator: ComfortZoneMigrations.migrator,
      configuration: ComfortZoneDatabase.configuration
    )

    #expect(problems == [])
  }

  @Test func hasTheColumnsOfTheSpec() throws {
    let database = try migratedDatabase()

    let presets = try database.read { try columns(of: "presets", in: $0) }
    let favoriteZones = try database.read { try columns(of: "favoriteZones", in: $0) }
    #expect(
      presets == [
        "id", "name", "climateMode", "primaryTemperature", "secondaryTemperature", "fanSpeed",
        "oscillates", "lightsMode", "brightness", "createdAt", "updatedAt", "deletedAt",
      ]
    )
    #expect(favoriteZones == ["id", "homeName", "zoneName", "createdAt", "updatedAt", "deletedAt"])
  }

  @Test func aRowWithNoIDGetsALowerCaseUUID() throws {
    let database = try migratedDatabase()

    try withDependencies {
      $0.uuid = .constant(try #require(UUID(uuidString: "DEADBEEF-0000-4000-8000-00000000000A")))
    } operation: {
      try database.write { db in
        try #sql(#"INSERT INTO "presets" ("name") VALUES ('Cozy')"#).execute(db)
      }
    }
    try withDependencies {
      $0.uuid = .constant(try #require(UUID(uuidString: "DEADBEEF-0000-4000-8000-00000000000B")))
    } operation: {
      try database.write { db in
        try #sql(#"INSERT INTO "favoriteZones" ("id", "zoneName") VALUES (NULL, 'Downstairs')"#).execute(db)
      }
    }

    let preset = try database.read { db in
      try #sql(#"SELECT "id" || ' ' || "name" FROM "presets""#, as: String.self).fetchOne(db)
    }
    let favorite = try database.read { db in
      try #sql(#"SELECT "id" || ' ' || "zoneName" FROM "favoriteZones""#, as: String.self).fetchOne(db)
    }
    #expect(preset == "deadbeef-0000-4000-8000-00000000000a Cozy")
    #expect(favorite == "deadbeef-0000-4000-8000-00000000000b Downstairs")
  }

  private func columns(of table: String, in db: Database) throws -> [String] {
    try #sql(#"SELECT "name" FROM pragma_table_info(\#(bind: table)) ORDER BY "cid""#, as: String.self)
      .fetchAll(db)
  }
}
