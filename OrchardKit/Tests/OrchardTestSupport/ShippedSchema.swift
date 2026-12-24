import Foundation
import SQLiteData

/// The database of one schema version, as fixed SQL text: its tables, some rows
/// and the `grdb_migrations` rows.
///
/// Each version that merged has one, in a file of its own in the applet's
/// `ShippedSchemas` folder. The text never uses the applet's migrations or
/// models, so it stays the same when they change. A merged file never changes
/// (`Scripts/check-fixtures.sh`).
public struct ShippedSchema: Sendable {
  /// The number of migrations that the version has.
  public let version: Int
  public let sql: String

  public init(version: Int, sql: String) {
    self.version = version
    self.sql = sql
  }

  /// Makes a database file at `url`, which must not exist yet, in WAL mode as
  /// on a device. `configuration` is the applet's own, because the text can use
  /// its functions.
  public func write(to url: URL, configuration: Configuration) throws {
    let path = url.path(percentEncoded: false)
    guard !FileManager.default.fileExists(atPath: path) else { throw CocoaError(.fileWriteFileExists) }
    let database = try DatabasePool(path: path, configuration: configuration)
    try database.write { try $0.execute(sql: sql) }
    try database.close()
  }
}

/// A place where the shipped schemas and the migrations of an applet disagree.
public enum ShippedSchemaProblem: Equatable, Sendable, CustomStringConvertible {
  /// A migration has no shipped schema. `sql` is the schema to put in it. It has no rows.
  case missing(version: Int, sql: String)
  /// A shipped schema has no migration, or its version has two shipped schemas.
  case extra(version: Int)
  /// The migrations up to this version make other tables than the ones that shipped.
  case schema(version: Int, shipped: String, migrated: String)
  /// The shipped schema has other migration identifiers.
  case identifiers(version: Int, shipped: [String], migrated: [String])

  public var description: String {
    switch self {
    case .missing(let version, let sql):
      """
      Version \(version) has no file in ShippedSchemas. Add one with this SQL and some rows. \
      A merged one never changes.
      \(sql)
      """
    case .extra(let version):
      "Version \(version) has a shipped schema with no migration of its own."
    case .schema(let version, let shipped, let migrated):
      """
      The migrations no longer make version \(version) as it shipped. A merged migration never changes.
      Shipped:
      \(shipped)
      Migrated:
      \(migrated)
      """
    case .identifiers(let version, let shipped, let migrated):
      "Version \(version) shipped with the migrations \(shipped), and the code has \(migrated)."
    }
  }
}

/// Every place where `shipped` and the migrations of `migrator` disagree. An
/// empty array means that each migration has its shipped schema, and still
/// makes it.
public func shippedSchemaProblems(
  _ shipped: [ShippedSchema],
  migrator: DatabaseMigrator,
  configuration: Configuration
) throws -> [ShippedSchemaProblem] {
  let identifiers = migrator.migrations
  var problems: [ShippedSchemaProblem] = []
  for (index, identifier) in identifiers.enumerated() {
    let version = index + 1
    let migrated = try DatabaseQueue(configuration: configuration)
    try migrator.migrate(migrated, upTo: identifier)
    let migratedSQL = try migrated.read(schemaText)
    guard let schema = shipped.first(where: { $0.version == version }) else {
      let rows = identifiers.prefix(version).map {
        "INSERT INTO grdb_migrations VALUES ('\($0.replacing("'", with: "''"))');"
      }
      let table = "CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);"
      problems.append(
        .missing(version: version, sql: ([table] + rows + [migratedSQL]).joined(separator: "\n"))
      )
      continue
    }
    let database = try DatabaseQueue(configuration: configuration)
    try database.write { try $0.execute(sql: schema.sql) }
    let shippedSQL = try database.read(schemaText)
    if shippedSQL != migratedSQL {
      problems.append(.schema(version: version, shipped: shippedSQL, migrated: migratedSQL))
    }
    let applied = try database.read(migrator.appliedIdentifiers).sorted()
    let expected = identifiers.prefix(version).sorted()
    if applied != expected {
      problems.append(.identifiers(version: version, shipped: applied, migrated: expected))
    }
  }
  var known = Set(identifiers.indices.map { $0 + 1 })
  for schema in shipped where known.remove(schema.version) == nil {
    problems.append(.extra(version: schema.version))
  }
  return problems
}

/// The SQL of every table, index, trigger and view of `db`, in the order of
/// their names. SQLite's own tables and GRDB's `grdb_migrations` are left out.
private func schemaText(of db: Database) throws -> String {
  try #sql(
    """
    SELECT "sql" || ';' FROM "sqlite_master"
    WHERE "sql" IS NOT NULL AND substr("name", 1, 7) <> 'sqlite_' AND substr("name", 1, 5) <> 'grdb_'
    ORDER BY "type" = 'table' DESC, "name"
    """,
    as: String.self
  )
  .fetchAll(db)
  .joined(separator: "\n")
}
