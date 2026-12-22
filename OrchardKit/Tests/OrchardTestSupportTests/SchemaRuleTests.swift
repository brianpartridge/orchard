import OrchardTestSupport
import SQLiteData
import Testing

/// One table that follows CloudKit's rules, and one failing table for each rule.
@Suite struct SchemaRuleTests {
  func violations(_ sql: String) throws -> [SchemaViolation] {
    let database = try DatabaseQueue()
    return try database.write { db in
      try db.execute(sql: sql)
      return try schemaViolations(in: db)
    }
  }

  @Test func aGoodTableBreaksNoRule() throws {
    #expect(
      try violations(
        """
        CREATE TABLE "lists" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid())
        ) STRICT;
        CREATE TABLE "items" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "listID" TEXT NOT NULL REFERENCES "lists"("id"),
          "title" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
          "position" REAL NOT NULL ON CONFLICT REPLACE DEFAULT 0,
          "note" TEXT,
          "createdAt" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (strftime('%Y-%m-%d %H:%M:%f', 'now')),
          "deletedAt" TEXT
        ) STRICT;
        CREATE INDEX "items_on_listID" ON "items"("listID");
        ALTER TABLE "items" ADD COLUMN "count" INTEGER NOT NULL ON CONFLICT REPLACE DEFAULT 0;
        """
      ) == []
    )
  }

  @Test func theIDNeedsTheFullForm() throws {
    #expect(
      try violations(
        """
        CREATE TABLE "plain" ("id" TEXT PRIMARY KEY);
        CREATE TABLE "noReplace" ("id" TEXT PRIMARY KEY NOT NULL DEFAULT (uuid()));
        CREATE TABLE "noDefault" ("id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE);
        CREATE TABLE "integer" ("id" INTEGER PRIMARY KEY);
        CREATE TABLE "otherName" ("key" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()));
        CREATE TABLE "twoColumns" (
          "id" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "other" TEXT NOT NULL ON CONFLICT REPLACE DEFAULT '',
          PRIMARY KEY ("id", "other")
        );
        CREATE TABLE "noKey" ("title" TEXT);
        """
      ) == [
        SchemaViolation(.idForm, table: "integer"),
        SchemaViolation(.idForm, table: "noDefault"),
        SchemaViolation(.idForm, table: "noKey"),
        SchemaViolation(.idForm, table: "noReplace"),
        SchemaViolation(.idForm, table: "otherName"),
        SchemaViolation(.idForm, table: "plain"),
        SchemaViolation(.idForm, table: "twoColumns"),
      ]
    )
  }

  @Test func aNotNullColumnReplacesNullWithItsDefault() throws {
    #expect(
      try violations(
        """
        CREATE TABLE "items" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "plainDefault" TEXT NOT NULL DEFAULT '',
          "noDefault" TEXT NOT NULL ON CONFLICT REPLACE,
          "nothing" INTEGER NOT NULL
        );
        ALTER TABLE "items" ADD COLUMN "added" INTEGER NOT NULL DEFAULT 0;
        """
      ) == [
        SchemaViolation(.notNullWithoutReplaceDefault, table: "items", name: "plainDefault"),
        SchemaViolation(.notNullWithoutReplaceDefault, table: "items", name: "noDefault"),
        SchemaViolation(.notNullWithoutReplaceDefault, table: "items", name: "nothing"),
        SchemaViolation(.notNullWithoutReplaceDefault, table: "items", name: "added"),
      ]
    )
  }

  @Test func onlyThePrimaryKeyIsUnique() throws {
    #expect(
      try violations(
        """
        CREATE TABLE "items" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "code" TEXT UNIQUE,
          "date" TEXT
        );
        CREATE UNIQUE INDEX "items_on_date" ON "items"("date");
        """
      ) == [
        SchemaViolation(.unique, table: "items", name: "items_on_date"),
        SchemaViolation(.unique, table: "items", name: "sqlite_autoindex_items_2"),
      ]
    )
  }

  @Test func noColumnHasAReservedName() throws {
    #expect(
      try violations(
        """
        CREATE TABLE "items" (
          "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
          "recordName" TEXT,
          "creationDate" TEXT,
          "sqlitedata_state" TEXT
        )
        """
      ) == [
        SchemaViolation(.reservedName, table: "items", name: "recordName"),
        SchemaViolation(.reservedName, table: "items", name: "creationDate"),
        SchemaViolation(.reservedName, table: "items", name: "sqlitedata_state"),
      ]
    )
  }
}
