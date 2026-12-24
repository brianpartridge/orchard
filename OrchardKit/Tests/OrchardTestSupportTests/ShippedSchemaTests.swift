import Foundation
import OrchardTestSupport
import SQLiteData
import Testing

@Suite struct ShippedSchemaTests {
  let versionOne = ShippedSchema(
    version: 1,
    sql: """
      CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);
      INSERT INTO grdb_migrations VALUES ('v1');
      CREATE TABLE "items" ("title" TEXT);
      INSERT INTO "items" VALUES ('First');
      """
  )

  func migrator(_ migrations: [(identifier: String, sql: String)]) -> DatabaseMigrator {
    var migrator = DatabaseMigrator()
    for migration in migrations {
      migrator.registerMigration(migration.identifier) { try $0.execute(sql: migration.sql) }
    }
    return migrator
  }

  func problems(
    _ shipped: [ShippedSchema],
    _ migrations: [(identifier: String, sql: String)]
  ) throws -> [ShippedSchemaProblem] {
    try shippedSchemaProblems(shipped, migrator: migrator(migrations), configuration: Configuration())
  }

  @Test func acceptsAMigrationThatMakesItsShippedSchema() throws {
    #expect(try problems([versionOne], [("v1", #"CREATE TABLE "items" ("title" TEXT)"#)]) == [])
  }

  @Test func aMigrationWithNoShippedSchemaGivesTheTextToAdd() throws {
    let migrations = [
      ("v1", #"CREATE TABLE "items" ("title" TEXT)"#),
      ("v2: add Brian's note", #"ALTER TABLE "items" ADD COLUMN "note" TEXT"#),
    ]

    let sql = """
      CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);
      INSERT INTO grdb_migrations VALUES ('v1');
      INSERT INTO grdb_migrations VALUES ('v2: add Brian''s note');
      CREATE TABLE "items" ("title" TEXT, "note" TEXT);
      """
    #expect(try problems([versionOne], migrations) == [.missing(version: 2, sql: sql)])
    #expect(try problems([versionOne, ShippedSchema(version: 2, sql: sql)], migrations) == [])
  }

  @Test func findsAChangedTable() throws {
    #expect(
      try problems([versionOne], [("v1", #"CREATE TABLE "items" ("title" TEXT, "note" TEXT)"#)]) == [
        .schema(
          version: 1,
          shipped: #"CREATE TABLE "items" ("title" TEXT);"#,
          migrated: #"CREATE TABLE "items" ("title" TEXT, "note" TEXT);"#
        )
      ]
    )
  }

  @Test func findsAChangedIndex() throws {
    let migration = """
      CREATE TABLE "items" ("title" TEXT);
      CREATE INDEX "titles" ON "items" ("title");
      """
    #expect(
      try problems([versionOne], [("v1", migration)]) == [
        .schema(
          version: 1,
          shipped: #"CREATE TABLE "items" ("title" TEXT);"#,
          migrated: """
            CREATE TABLE "items" ("title" TEXT);
            CREATE INDEX "titles" ON "items" ("title");
            """
        )
      ]
    )
  }

  @Test func findsAChangedIdentifier() throws {
    #expect(
      try problems([versionOne], [("v1: items", #"CREATE TABLE "items" ("title" TEXT)"#)]) == [
        .identifiers(version: 1, shipped: ["v1"], migrated: ["v1: items"])
      ]
    )
  }

  @Test func findsAShippedSchemaWithNoMigration() throws {
    #expect(try problems([versionOne], []) == [.extra(version: 1)])
  }

  @Test func neverWritesOverAFile() throws {
    let file = URL.temporaryDirectory.appending(component: "ShippedSchemaTests-\(UUID().uuidString)")
    try Data("mine".utf8).write(to: file)

    #expect(throws: CocoaError(.fileWriteFileExists)) {
      try versionOne.write(to: file, configuration: Configuration())
    }
    #expect(try Data(contentsOf: file) == Data("mine".utf8))
  }
}
