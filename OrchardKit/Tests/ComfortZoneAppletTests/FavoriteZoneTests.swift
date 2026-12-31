import Dependencies
import Foundation
import SQLiteData
import Testing

@testable import ComfortZoneApplet

@Suite struct FavoriteZoneTests {
  let older = Date(timeIntervalSince1970: 1_796_000_000)
  let newer = Date(timeIntervalSince1970: 1_796_050_000)
  let now = Date(timeIntervalSince1970: 1_796_100_000)

  func favorite(
    _ id: Int,
    home: String = "Willow House",
    zone: String = "Downstairs",
    createdAt: Date? = nil,
    deletedAt: Date? = nil
  ) -> FavoriteZone {
    FavoriteZone(
      id: UUID(id),
      homeName: home,
      zoneName: zone,
      createdAt: createdAt ?? older,
      updatedAt: deletedAt ?? createdAt ?? older,
      deletedAt: deletedAt
    )
  }

  func database(with favorites: [FavoriteZone]) throws -> DatabaseQueue {
    let database = try migratedDatabase()
    try database.write { db in
      try FavoriteZone.insert { favorites }.execute(db)
    }
    return database
  }

  func isFavorite(_ home: String, _ zone: String, in database: DatabaseQueue) throws -> Bool {
    try database.read { try FavoriteZone.isFavorite(home: home, zone: zone, in: $0) }
  }

  func star(_ home: String, _ zone: String, in database: DatabaseQueue, newID: Int = 99) throws {
    try database.write { db in
      try FavoriteZone.star(home: home, zone: zone, now: now, in: db) { UUID(newID) }
    }
  }

  func all(in database: DatabaseQueue) throws -> [FavoriteZone] {
    try database.read { try FavoriteZone.order(by: \.id).fetchAll($0) }
  }

  @Test func aZoneIsAFavoriteWhenAnyRowIsLive() throws {
    let database = try database(with: [
      favorite(1, deletedAt: newer),
      favorite(2),
      favorite(3, zone: "Upstairs", deletedAt: newer),
    ])

    #expect(try isFavorite("Willow House", "Downstairs", in: database))
    #expect(try !isFavorite("Willow House", "Upstairs", in: database))
    #expect(try !isFavorite("Willow House", "Garden", in: database))
  }

  @Test func starRestoresTheNewestRow() throws {
    let database = try database(with: [
      favorite(1, createdAt: older, deletedAt: now),
      favorite(2, createdAt: newer, deletedAt: newer),
      favorite(3, zone: "Upstairs", createdAt: now, deletedAt: now),
    ])

    try star("Willow House", "Downstairs", in: database)

    #expect(
      try all(in: database) == [
        favorite(1, createdAt: older, deletedAt: now),
        FavoriteZone(
          id: UUID(2),
          homeName: "Willow House",
          zoneName: "Downstairs",
          createdAt: newer,
          updatedAt: now
        ),
        favorite(3, zone: "Upstairs", createdAt: now, deletedAt: now),
      ]
    )
    #expect(try isFavorite("Willow House", "Downstairs", in: database))
  }

  @Test func starWithNoRowInsertsOne() throws {
    let database = try migratedDatabase()

    try star("Willow House", "Downstairs", in: database, newID: 7)

    #expect(
      try all(in: database) == [
        FavoriteZone(
          id: UUID(7),
          homeName: "Willow House",
          zoneName: "Downstairs",
          createdAt: now,
          updatedAt: now
        )
      ]
    )
  }

  @Test func starTwiceAddsNoRow() throws {
    let database = try migratedDatabase()

    try star("Willow House", "Downstairs", in: database, newID: 7)
    let once = try all(in: database)
    try star("Willow House", "Downstairs", in: database, newID: 8)

    #expect(try all(in: database) == once)
  }

  @Test func removingTheStarDeletesEveryRowSoftly() throws {
    let database = try database(with: [
      favorite(1, createdAt: older),
      favorite(2, createdAt: newer),
      favorite(3, createdAt: older, deletedAt: newer),
    ])

    try database.write { db in
      try FavoriteZone.removeStar(home: "Willow House", zone: "Downstairs", now: now, in: db)
    }

    let rows = try all(in: database)
    #expect(rows.count == 3)
    #expect(rows.map(\.deletedAt) == [now, now, newer])
    #expect(rows.map(\.updatedAt) == [now, now, newer])
    #expect(try !isFavorite("Willow House", "Downstairs", in: database))
  }

  @Test func twoRowsForOneZoneAreOneFavorite() throws {
    let database = try database(with: [
      favorite(1, createdAt: older),
      favorite(2, createdAt: newer),
    ])

    #expect(try isFavorite("Willow House", "Downstairs", in: database))
    try star("Willow House", "Downstairs", in: database)
    #expect(try all(in: database).count == 2)
    try database.write { db in
      try FavoriteZone.removeStar(home: "Willow House", zone: "Downstairs", now: now, in: db)
    }
    #expect(try !isFavorite("Willow House", "Downstairs", in: database))
  }

  @Test func namesMatchExactly() throws {
    let database = try database(with: [favorite(1)])

    #expect(try isFavorite("Willow House", "Downstairs", in: database))
    #expect(try !isFavorite("Willow House", "downstairs", in: database))
    #expect(try !isFavorite("Willow House", "Downstairs ", in: database))
    #expect(try !isFavorite("willow house", "Downstairs", in: database))
    try star("Willow House", "downstairs", in: database, newID: 2)
    #expect(try all(in: database).map(\.zoneName) == ["Downstairs", "downstairs"])
  }

  @Test func anotherHomeKeepsItsStars() throws {
    let database = try database(with: [
      favorite(1),
      favorite(2, home: "Birch Cottage"),
    ])

    try database.write { db in
      try FavoriteZone.removeStar(home: "Willow House", zone: "Downstairs", now: now, in: db)
    }

    #expect(try !isFavorite("Willow House", "Downstairs", in: database))
    #expect(try isFavorite("Birch Cottage", "Downstairs", in: database))
    #expect(try all(in: database)[1] == favorite(2, home: "Birch Cottage"))
  }
}
