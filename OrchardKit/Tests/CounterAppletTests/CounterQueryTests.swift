import Dependencies
import Foundation
import SQLiteData
import Testing

@testable import CounterApplet

@Suite struct CounterQueryTests {
  let created = Date(timeIntervalSince1970: 1_796_000_000)
  let deleted = Date(timeIntervalSince1970: 1_796_100_000)

  func counter(_ id: Int, _ title: String, position: Double, deletedAt: Date? = nil) -> Counter {
    Counter(
      id: UUID(id),
      title: title,
      position: position,
      createdAt: created,
      updatedAt: created,
      deletedAt: deletedAt
    )
  }

  func database(with counters: [Counter]) throws -> DatabaseQueue {
    let database = try migratedDatabase()
    try database.write { db in
      try Counter.insert { counters }.execute(db)
    }
    return database
  }

  @Test func theListHidesDeletedCounters() throws {
    let database = try database(with: [
      counter(1, "Coffee", position: 1),
      counter(2, "Old", position: 2, deletedAt: deleted),
      counter(3, "Tea", position: 3),
    ])

    let listed = try database.read { try Counter.listed.fetchAll($0) }

    #expect(listed.map(\.title) == ["Coffee", "Tea"])
    let all = try database.read { try Counter.fetchCount($0) }
    #expect(all == 3)
  }

  @Test func theListIsInPositionOrder() throws {
    let database = try database(with: [
      counter(1, "Third", position: 3),
      counter(2, "First", position: -1),
      counter(3, "Second", position: 1.5),
    ])

    let listed = try database.read { try Counter.listed.fetchAll($0) }

    #expect(listed.map(\.title) == ["First", "Second", "Third"])
  }

  @Test func aNewCounterGoesAfterTheLast() throws {
    let database = try database(with: [
      counter(1, "Coffee", position: 1),
      counter(2, "Tea", position: 2.5),
    ])

    #expect(try database.read { try Counter.positionAfterLast($0) } == 3.5)
  }

  @Test func aNewCounterGoesAfterADeletedOne() throws {
    let database = try database(with: [
      counter(1, "Coffee", position: 1),
      counter(2, "Old", position: 4, deletedAt: deleted),
    ])

    #expect(try database.read { try Counter.positionAfterLast($0) } == 5)
  }

  @Test func theFirstCounterGetsPositionOne() throws {
    let database = try migratedDatabase()

    #expect(try database.read { try Counter.positionAfterLast($0) } == 1)
  }
}
