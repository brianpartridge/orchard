import Foundation
import SQLiteData

/// A place where a database schema breaks one of CloudKit's rules, from the
/// `applet-persistence` skill.
public struct SchemaViolation: Hashable, Sendable, CustomStringConvertible {
  public enum Rule: Hashable, Sendable {
    /// The table has no `"id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid())`
    /// as its only primary key.
    case idForm
    /// A `NOT NULL` column that is not the id or a foreign key has no
    /// `NOT NULL ON CONFLICT REPLACE DEFAULT <value>`.
    case notNullWithoutReplaceDefault
    /// A `UNIQUE` constraint or index other than the primary key.
    case unique
    /// A column has the name of a CloudKit system field, or starts with `sqlitedata`.
    case reservedName
  }

  public let rule: Rule
  public let table: String
  /// The column, or the index for ``Rule/unique``. `nil` when the whole table breaks the rule.
  public let name: String?

  public init(_ rule: Rule, table: String, name: String? = nil) {
    self.rule = rule
    self.table = table
    self.name = name
  }

  public var description: String {
    "\(rule) in \(table)" + (name.map { ".\($0)" } ?? "")
  }
}

/// Every place where the tables of `db` break CloudKit's rules, sorted by
/// table, then by the order of the checks. An empty array means the schema
/// follows them.
///
/// It reads `sqlite_master`, `PRAGMA table_info`, `PRAGMA index_list` and
/// `PRAGMA foreign_key_list`. SQLite's own tables and GRDB's `grdb_migrations`
/// are not checked.
public func schemaViolations(in db: Database) throws -> [SchemaViolation] {
  let tables = try #sql(
    """
    SELECT "name", "sql" FROM "sqlite_master"
    WHERE "type" = 'table' AND substr("name", 1, 7) <> 'sqlite_' AND substr("name", 1, 5) <> 'grdb_'
    ORDER BY "name"
    """,
    as: TableRow.self
  )
  .fetchAll(db)
  var violations: [SchemaViolation] = []
  for table in tables {
    violations += try violationsOfTable(
      table.name,
      definitions: columnDefinitions(in: table.sql ?? ""),
      in: db
    )
  }
  return violations
}

@Selection private struct TableRow {
  var name: String
  var sql: String?
}

/// A row of `PRAGMA table_info`.
@Selection private struct Column {
  var name: String
  var type: String
  var notNull: Bool
  var defaultValue: String?
  var primaryKeyIndex: Int
}

/// A row of `PRAGMA index_list`.
@Selection private struct Index {
  var name: String
  var isUnique: Bool
  var origin: String
}

private let reservedNames: Set<String> = [
  "recordname", "recordid", "recordtype", "creationdate", "modificationdate",
  "creatoruserrecordid", "lastmodifieduserrecordid", "recordchangetag", "etag",
  "modifiedbydevice",
]

private func violationsOfTable(
  _ table: String,
  definitions: [String: String],
  in db: Database
) throws -> [SchemaViolation] {
  let columns = try #sql(
    #"SELECT "name", "type", "notnull", "dflt_value", "pk" FROM pragma_table_info(\#(bind: table)) ORDER BY "cid""#,
    as: Column.self
  )
  .fetchAll(db)
  let foreignKeys = Set(
    try #sql(#"SELECT "from" FROM pragma_foreign_key_list(\#(bind: table))"#, as: String.self)
      .fetchAll(db)
      .map { $0.lowercased() }
  )
  let replacesNull = { (column: Column) in
    definitions[column.name.lowercased()].map(hasReplaceOnConflict) ?? false
  }
  var violations: [SchemaViolation] = []

  let primaryKey = columns.filter { $0.primaryKeyIndex > 0 }
  if primaryKey.count != 1
    || primaryKey[0].name != "id"
    || primaryKey[0].type.uppercased() != "TEXT"
    || !primaryKey[0].notNull
    || primaryKey[0].defaultValue.map(unwrapped) != "uuid()"
    || !replacesNull(primaryKey[0])
  {
    violations.append(SchemaViolation(.idForm, table: table))
  }

  for column in columns
  where column.notNull && column.primaryKeyIndex == 0 && !foreignKeys.contains(column.name.lowercased())
    && (column.defaultValue == nil || !replacesNull(column))
  {
    violations.append(SchemaViolation(.notNullWithoutReplaceDefault, table: table, name: column.name))
  }

  let indexes = try #sql(
    #"SELECT "name", "unique", "origin" FROM pragma_index_list(\#(bind: table)) ORDER BY "name""#,
    as: Index.self
  )
  .fetchAll(db)
  for index in indexes where index.isUnique && index.origin != "pk" {
    violations.append(SchemaViolation(.unique, table: table, name: index.name))
  }

  for column in columns
  where reservedNames.contains(column.name.lowercased()) || column.name.lowercased().hasPrefix("sqlitedata") {
    violations.append(SchemaViolation(.reservedName, table: table, name: column.name))
  }
  return violations
}

/// `sql` with its outer brackets and spaces gone, in lower case: `(uuid())` is `uuid()`.
private func unwrapped(_ sql: String) -> String {
  var text = sql.trimmingCharacters(in: .whitespaces).lowercased()
  while text.hasPrefix("("), text.hasSuffix(")"), depthNeverReachesZero(inside: text) {
    text = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
  }
  return text
}

/// Whether the first bracket of `text` closes only at its last character.
private func depthNeverReachesZero(inside text: String) -> Bool {
  var depth = 0
  for (offset, character) in text.enumerated() {
    if character == "(" { depth += 1 }
    if character == ")" { depth -= 1 }
    if depth == 0 && offset < text.count - 1 { return false }
  }
  return true
}

private func hasReplaceOnConflict(_ definition: String) -> Bool {
  definition.range(
    of: #"NOT\s+NULL\s+ON\s+CONFLICT\s+REPLACE"#,
    options: [.regularExpression, .caseInsensitive]
  ) != nil
}

/// The definition of each column in a `CREATE TABLE` statement, by the column's
/// name in lower case. A column that `ALTER TABLE ... ADD COLUMN` added is in
/// the statement too, because SQLite writes it there. Table constraints, such
/// as `PRIMARY KEY (...)`, are left out.
private func columnDefinitions(in sql: String) -> [String: String] {
  guard let open = sql.firstIndex(of: "("), let close = sql.lastIndex(of: ")"), open < close else {
    return [:]
  }
  var definitions: [String: String] = [:]
  for part in topLevelParts(of: sql[sql.index(after: open)..<close]) {
    let definition = part.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let name = leadingName(of: definition) else { continue }
    definitions[name.lowercased()] = definition
  }
  return definitions
}

private let tableConstraintWords: Set<String> = ["constraint", "primary", "unique", "check", "foreign"]

/// The column name at the start of a column definition, without its quotes.
/// `nil` for a table constraint.
private func leadingName(of definition: String) -> String? {
  guard let first = definition.first else { return nil }
  let closing: [Character: Character] = ["\"": "\"", "`": "`", "[": "]", "'": "'"]
  if let end = closing[first] {
    let rest = definition.dropFirst()
    guard let index = rest.firstIndex(of: end) else { return nil }
    return String(rest[..<index])
  }
  let word = String(definition.prefix { !$0.isWhitespace && $0 != "(" })
  return tableConstraintWords.contains(word.lowercased()) ? nil : word
}

/// The parts of `text` between commas that are outside brackets and quotes.
private func topLevelParts(of text: Substring) -> [String] {
  var parts: [String] = []
  var current = ""
  var depth = 0
  var quote: Character?
  for character in text {
    if let open = quote {
      current.append(character)
      if character == (open == "[" ? "]" : open) { quote = nil }
      continue
    }
    switch character {
    case "\"", "'", "`", "[":
      quote = character
    case "(":
      depth += 1
    case ")":
      depth -= 1
    case "," where depth == 0:
      parts.append(current)
      current = ""
      continue
    default:
      break
    }
    current.append(character)
  }
  parts.append(current)
  return parts
}
