import Dependencies
import Foundation
import SQLiteData
import Testing

@testable import QuotesApplet

@Suite struct DeliveryTests {
  let database: DatabaseQueue

  init() throws {
    database = try migratedDatabase()
  }

  func save(_ date: String, scheduledAt: Date, quoteID: String) throws -> Delivery {
    try withDependencies {
      $0.uuid = .incrementing
    } operation: {
      try database.write { db in
        try Delivery.save(date: date, scheduledAt: scheduledAt, in: db) { quoteID }
      }
    }
  }

  func delivery(_ id: Int, _ date: String, isFavorite: Bool = false) throws -> Delivery {
    Delivery(
      id: UUID(id),
      date: date,
      quoteID: "quote-\(id)",
      scheduledAt: try .utc("\(date)T08:00:00.000"),
      isFavorite: isFavorite
    )
  }

  @Test func savingANewDateAddsItsRow() throws {
    let saved = try save("2026-12-11", scheduledAt: try .utc("2026-12-11T08:00:00.000"), quoteID: "austen-01")

    let rows = try database.read { try Delivery.all.fetchAll($0) }
    #expect(
      rows == [
        Delivery(
          id: UUID(0),
          date: "2026-12-11",
          quoteID: "austen-01",
          scheduledAt: try .utc("2026-12-11T08:00:00.000")
        )
      ]
    )
    #expect(saved == rows.first)
  }

  @Test func savingADateTwiceKeepsOneRow() throws {
    let first = try save("2026-12-11", scheduledAt: try .utc("2026-12-11T08:00:00.000"), quoteID: "austen-01")
    let opened = try Date.utc("2026-12-11T08:05:00.500")
    try database.write { db in
      try Delivery.find(first.id).update {
        $0.isFavorite = true
        $0.openedAt = #bind(opened)
      }
      .execute(db)
    }

    let second = try save(
      "2026-12-11",
      scheduledAt: try .utc("2026-12-11T09:30:00.000"),
      quoteID: "dickens-02"
    )

    let rows = try database.read { try Delivery.all.fetchAll($0) }
    let expected = Delivery(
      id: first.id,
      date: "2026-12-11",
      quoteID: "austen-01",
      scheduledAt: try .utc("2026-12-11T09:30:00.000"),
      openedAt: opened,
      isFavorite: true
    )
    #expect(rows == [expected])
    #expect(second == expected)
  }

  @Test func updatingKeepsTheFavourite() throws {
    let favourite = try delivery(1, "2026-12-11", isFavorite: true)
    try database.write { db in
      try Delivery.insert { favourite }.execute(db)
    }

    let saved = try database.write { db in
      try Delivery.save(date: "2026-12-11", scheduledAt: try .utc("2026-12-11T07:00:00.000"), in: db) {
        Issue.record("A date that has a row keeps its quote.")
        return "dickens-02"
      }
    }

    #expect(saved.isFavorite)
    #expect(saved.quoteID == "quote-1")
    let stored = try database.read { try Delivery.find(UUID(1)).fetchOne($0) }
    #expect(stored?.isFavorite == true)
    #expect(stored?.quoteID == "quote-1")
  }

  @Test func aDateWithTwoRowsUsesTheLowestID() throws {
    let rows = [try delivery(2, "2026-12-11"), try delivery(1, "2026-12-11", isFavorite: true)]
    try database.write { db in
      try Delivery.insert { rows }.execute(db)
    }

    let saved = try save("2026-12-11", scheduledAt: try .utc("2026-12-11T09:00:00.000"), quoteID: "new")

    #expect(saved.id == UUID(1))
    #expect(saved.isFavorite)
    let other = try database.read { try Delivery.find(UUID(2)).fetchOne($0) }
    #expect(other == (try delivery(2, "2026-12-11")))
  }

  @Test func historyHidesFutureDays() throws {
    let rows = [
      try delivery(1, "2026-12-09"),
      try delivery(2, "2026-12-12"),
      try delivery(3, "2026-12-11"),
      try delivery(4, "2026-12-10"),
    ]
    try database.write { db in
      try Delivery.insert { rows }.execute(db)
    }

    let history = try database.read { try Delivery.history(through: "2026-12-11").fetchAll($0) }

    #expect(history.map(\.date) == ["2026-12-11", "2026-12-10", "2026-12-09"])
  }
}
