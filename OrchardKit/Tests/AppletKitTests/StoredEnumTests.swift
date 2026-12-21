import AppletKit
import Foundation
import SQLiteData
import Testing

@Suite
struct StoredEnumTests {
  @Test
  func anUnknownTextReads() {
    let priority = Priority(rawValue: "urgent")

    #expect(priority == .unknown("urgent"))
    #expect(priority.resolved == .medium)
  }

  @Test
  func aKnownTextReadsAsItsCase() {
    let priority = Priority(rawValue: "high")

    #expect(priority.rawValue == "high")
    #expect(priority.resolved == .high)
    #expect(Priority.allCases.contains(priority))
  }

  @Test
  func anUnknownTextIsWrittenBackUnchanged() throws {
    let database = try databaseWithAnUrgentChore()
    var chore = try #require(try database.read { db in try Chore.all.fetchOne(db) })

    chore.note = "Edited, priority untouched"
    try database.write { db in try Chore.update(chore).execute(db) }

    let saved = try database.read { db in try Chore.all.fetchOne(db) }
    let stored = try database.read { db in
      try String.fetchOne(db, sql: #"SELECT "priority" FROM "chores""#)
    }
    #expect(saved?.note == "Edited, priority untouched")
    #expect(stored == "urgent")
  }

  @Test
  func anUnknownTextSurvivesCodable() throws {
    let chore = Chore(id: try #require(UUID(uuidString: zeroID)), priority: .unknown("urgent"))

    let data = try JSONEncoder().encode(chore)

    #expect(String(decoding: data, as: UTF8.self).contains(#""priority":"urgent""#))
    #expect(try JSONDecoder().decode(Chore.self, from: data).priority.rawValue == "urgent")
  }

  @Test
  func allCasesHasNoUnknown() {
    #expect(Priority.allCases.map(\.rawValue) == ["low", "medium", "high"])
  }

  @Test
  func aFallbackThatIsNotAKnownCaseIsReported() {
    withKnownIssue {
      _ = Shade(rawValue: "teal").resolved
    }
  }

  @Test
  func aFallbackWithTheTextOfAKnownCaseResolvesToThatCase() {
    let resolved = Tone(rawValue: "loud").resolved

    let isTheKnownCase = if case .soft = resolved { true } else { false }
    #expect(isTheKnownCase)
  }

  @Test
  func anUnknownValueEqualsTheKnownCaseWithItsText() {
    let value = Priority.unknown("high")

    #expect(value == .high)
    #expect(Set([value, .high]).count == 1)
    #expect(value.resolved == .high)
    #expect(Priority.unknown("urgent") != .unknown("later"))
  }

  @Test
  func aRowWithAnUnknownTextDecodes() throws {
    let database = try databaseWithAnUrgentChore()

    let chore = try #require(try database.read { db in try Chore.all.fetchOne(db) })

    #expect(chore.priority == .unknown("urgent"))
    #expect(chore.priority.resolved == .medium)
  }

  /// An in-memory database with one chore whose priority this build does not know.
  private func databaseWithAnUrgentChore() throws -> DatabaseQueue {
    let database = try DatabaseQueue()
    try database.write { db in
      try #sql(
        """
        CREATE TABLE "chores" (
          "id" TEXT PRIMARY KEY NOT NULL,
          "priority" TEXT NOT NULL DEFAULT 'medium',
          "note" TEXT NOT NULL DEFAULT ''
        )
        """
      )
      .execute(db)
      try #sql(
        """
        INSERT INTO "chores" ("id", "priority") VALUES (\(bind: zeroID), 'urgent')
        """
      )
      .execute(db)
    }
    return database
  }
}

private enum Priority: StoredEnum, QueryBindable {
  case low
  case medium
  case high
  case unknown(String)

  static let allCases: [Priority] = [.low, .medium, .high]
  static let fallback: Priority = .medium

  var rawValue: String {
    switch self {
    case .low: "low"
    case .medium: "medium"
    case .high: "high"
    case .unknown(let text): text
    }
  }
}

/// A conformer with a mistake: its fallback is not one of its known cases.
private enum Shade: StoredEnum {
  case light
  case unknown(String)

  static let allCases: [Shade] = [.light]
  static let fallback: Shade = .unknown("dark")

  var rawValue: String {
    switch self {
    case .light: "light"
    case .unknown(let text): text
    }
  }
}

/// A conformer whose fallback is written as `unknown` with the text of a known case.
private enum Tone: StoredEnum {
  case soft
  case unknown(String)

  static let allCases: [Tone] = [.soft]
  static let fallback: Tone = .unknown("soft")

  var rawValue: String {
    switch self {
    case .soft: "soft"
    case .unknown(let text): text
    }
  }
}

private let zeroID = "00000000-0000-0000-0000-000000000000"

@Table
private struct Chore: Codable, Equatable {
  let id: UUID
  var priority: Priority
  var note = ""
}
