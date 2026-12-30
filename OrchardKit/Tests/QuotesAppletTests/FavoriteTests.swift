import Dependencies
import Foundation
import SQLiteData
import Testing

@testable import QuotesApplet

@Suite struct FavoriteTests {
  let database: DatabaseQueue
  let now: Date

  init() throws {
    database = try migratedDatabase()
    now = try .utc("2026-12-20T09:00:00.000")
  }

  func favorite(
    _ id: Int,
    _ quoteID: String,
    date: String = "2026-12-01",
    createdAt: String = "2026-12-01T08:00:00.000",
    deletedAt: String? = nil
  ) throws -> Favorite {
    Favorite(
      id: UUID(id),
      quoteID: quoteID,
      date: date,
      createdAt: try .utc(createdAt),
      updatedAt: try .utc(createdAt),
      deletedAt: try deletedAt.map { try .utc($0) }
    )
  }

  func seed(_ favorites: Favorite...) throws {
    try database.write { db in
      try Favorite.insert { favorites }.execute(db)
    }
  }

  func all() throws -> [Favorite] {
    try database.read { try Favorite.order(by: \.id).fetchAll($0) }
  }

  func isFavorite(_ quoteID: String) throws -> Bool {
    try database.read { try Favorite.isFavorite(quoteID: quoteID, in: $0) }
  }

  func add(_ quoteID: String, date: String) throws {
    try database.write { db in
      try Favorite.add(quoteID: quoteID, date: date, now: now, in: db) { UUID(99) }
    }
  }

  func remove(_ quoteID: String) throws {
    try database.write { db in
      try Favorite.remove(quoteID: quoteID, now: now, in: db)
    }
  }

  @Test func aQuoteIsAFavoriteWhenAnyRowIsLive() throws {
    try seed(
      try favorite(1, "austen-01", deletedAt: "2026-12-02T08:00:00.000"),
      try favorite(2, "austen-01"),
      try favorite(3, "dickens-01", deletedAt: "2026-12-02T08:00:00.000")
    )

    #expect(try isFavorite("austen-01"))
    #expect(try !isFavorite("dickens-01"))
    #expect(try !isFavorite("eliot-01"))
    #expect(try database.read { try Favorite.quoteIDs(in: $0) } == ["austen-01"])
  }

  @Test func addingRestoresTheNewestRow() throws {
    let older = try favorite(
      1,
      "austen-01",
      date: "2026-11-01",
      createdAt: "2026-11-01T08:00:00.000",
      deletedAt: "2026-11-02T08:00:00.000"
    )
    let newer = try favorite(
      2,
      "austen-01",
      date: "2026-12-01",
      createdAt: "2026-12-01T08:00:00.000",
      deletedAt: "2026-12-02T08:00:00.000"
    )
    let other = try favorite(3, "dickens-01", createdAt: "2026-12-10T08:00:00.000")
    try seed(older, newer, other)

    try add("austen-01", date: "2026-12-20")

    var restored = newer
    restored.date = "2026-12-20"
    restored.updatedAt = now
    restored.deletedAt = nil
    #expect(try all() == [older, restored, other])
    #expect(try isFavorite("austen-01"))
  }

  @Test func addingAQuoteWithNoRowInsertsOne() throws {
    let other = try favorite(1, "dickens-01")
    try seed(other)

    try add("austen-01", date: "2026-12-20")

    #expect(
      try all() == [
        other,
        Favorite(id: UUID(99), quoteID: "austen-01", date: "2026-12-20", createdAt: now, updatedAt: now),
      ]
    )
  }

  @Test func removingDeletesEveryRowSoftly() throws {
    let deleted = try favorite(1, "austen-01", deletedAt: "2026-11-02T08:00:00.000")
    let first = try favorite(2, "austen-01", date: "2026-12-01")
    let second = try favorite(3, "austen-01", date: "2026-12-05", createdAt: "2026-12-05T08:00:00.000")
    let other = try favorite(4, "dickens-01")
    try seed(deleted, first, second, other)

    try remove("austen-01")

    var firstRemoved = first
    firstRemoved.updatedAt = now
    firstRemoved.deletedAt = now
    var secondRemoved = second
    secondRemoved.updatedAt = now
    secondRemoved.deletedAt = now
    // Every row stays, and one deleted before keeps its dates.
    #expect(try all() == [deleted, firstRemoved, secondRemoved, other])
    #expect(try !isFavorite("austen-01"))
    #expect(try isFavorite("dickens-01"))
  }

  @Test func twoRowsForOneQuoteAreOneFavorite() throws {
    try seed(
      try favorite(1, "austen-01", date: "2026-12-01"),
      try favorite(2, "austen-01", date: "2026-12-05", createdAt: "2026-12-05T08:00:00.000")
    )

    #expect(try database.read { try Favorite.quoteIDs(in: $0) } == ["austen-01"])

    // Adding it again changes only the newest row, and adds none.
    try add("austen-01", date: "2026-12-20")

    #expect(try all().map(\.date) == ["2026-12-01", "2026-12-20"])
  }
}
