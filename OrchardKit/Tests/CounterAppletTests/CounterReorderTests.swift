import ComposableArchitecture
import Foundation
import SQLiteData
import Testing

@testable import CounterApplet

@MainActor
@Suite
struct CounterReorderTests: CounterScreenTests {
  let created = Date(timeIntervalSince1970: 1_796_000_000)
  let now = Date(timeIntervalSince1970: 1_796_200_000)
  let database: DatabaseQueue

  init() throws {
    database = try migratedDatabase()
  }

  @Test
  func movingSetsAPositionBetweenNeighbours() async throws {
    try seed(
      counter(-1, "Coffee", position: 1),
      counter(-2, "Tea", position: 2),
      counter(-3, "Water", position: 3)
    )
    let store = makeStore()
    try await store.state.$counters.load()

    await store.send(.view(.moved(IndexSet(integer: 2), to: 1)))
    await store.finish()

    var water = counter(-3, "Water", position: 1.5)
    water.updatedAt = now
    #expect(try all() == [counter(-1, "Coffee", position: 1), water, counter(-2, "Tea", position: 2)])
  }

  @Test
  func movingToTheTopAndTheBottom() async throws {
    try seed(
      counter(-1, "Coffee", position: 1),
      counter(-2, "Tea", position: 2),
      counter(-3, "Water", position: 3)
    )
    let store = makeStore()
    try await store.state.$counters.load()

    await store.send(.view(.moved(IndexSet(integer: 2), to: 0)))
    await store.finish()
    try await store.state.$counters.load()

    var water = counter(-3, "Water", position: 0)
    water.updatedAt = now
    #expect(try all() == [water, counter(-1, "Coffee", position: 1), counter(-2, "Tea", position: 2)])

    await store.send(.view(.moved(IndexSet(integer: 1), to: 3)))
    await store.finish()

    var coffee = counter(-1, "Coffee", position: 3)
    coffee.updatedAt = now
    #expect(try all() == [water, counter(-2, "Tea", position: 2), coffee])
  }

  @Test
  func renumbersWhenTheGapIsTooSmall() async throws {
    try seed(
      counter(-1, "Coffee", position: 1),
      counter(-2, "Tea", position: 1.000_000_5),
      counter(-4, "Juice", position: 1.5, deletedAt: created),
      counter(-3, "Water", position: 2)
    )
    let store = makeStore()
    try await store.state.$counters.load()

    await store.send(.view(.moved(IndexSet(integer: 2), to: 1)))
    await store.finish()

    // Every row is spread out in its old order, deleted ones too, then Water
    // goes between Coffee and Tea.
    var tea = counter(-2, "Tea", position: 2)
    tea.updatedAt = now
    var juice = counter(-4, "Juice", position: 3, deletedAt: created)
    juice.updatedAt = now
    var water = counter(-3, "Water", position: 1.5)
    water.updatedAt = now
    #expect(try all() == [counter(-1, "Coffee", position: 1), water, tea, juice])
  }

  @Test
  func aGapJustWideEnoughNeedsNoRenumbering() async throws {
    try seed(
      counter(-1, "Coffee", position: 1),
      counter(-2, "Tea", position: 1.000_002),
      counter(-3, "Water", position: 2)
    )
    let store = makeStore()
    try await store.state.$counters.load()

    await store.send(.view(.moved(IndexSet(integer: 2), to: 1)))
    await store.finish()

    var water = counter(-3, "Water", position: (1 + 1.000_002) / 2)
    water.updatedAt = now
    #expect(
      try all() == [counter(-1, "Coffee", position: 1), water, counter(-2, "Tea", position: 1.000_002)]
    )
  }

  @Test
  func movingTwoRowsKeepsTheirOrder() async throws {
    try seed(
      counter(-1, "Coffee", position: 1),
      counter(-2, "Tea", position: 2),
      counter(-3, "Water", position: 3),
      counter(-4, "Juice", position: 4)
    )
    let store = makeStore()
    try await store.state.$counters.load()

    await store.send(.view(.moved(IndexSet([0, 2]), to: 2)))
    await store.finish()

    // Coffee goes between Tea and Juice, then Water between Coffee and Juice.
    var coffee = counter(-1, "Coffee", position: 3)
    coffee.updatedAt = now
    var water = counter(-3, "Water", position: 3.5)
    water.updatedAt = now
    #expect(try all() == [counter(-2, "Tea", position: 2), coffee, water, counter(-4, "Juice", position: 4)])
  }

  @Test
  func aRestoredCounterOnTheSamePlaceAsAMovedOneHasAFixedOrder() async throws {
    // Coffee goes in last, so SQLite's own order on a tie would put it after Water.
    try seed(
      counter(-3, "Water", position: 3),
      counter(-2, "Tea", position: 2),
      counter(-1, "Coffee", position: 1, deletedAt: created)
    )
    let store = makeStore()
    try await store.state.$counters.load()

    await store.send(.view(.moved(IndexSet(integer: 1), to: 0)))
    await store.finish()
    try await database.write { db in
      try Counter.restore(UUID(-1), now: now, in: db)
    }
    try await store.state.$counters.load()

    // Water took Coffee's position 1, so the id decides: Coffee's is the smaller.
    var water = counter(-3, "Water", position: 1)
    water.updatedAt = now
    var coffee = counter(-1, "Coffee", position: 1)
    coffee.updatedAt = now
    #expect(store.state.counters == [coffee, water, counter(-2, "Tea", position: 2)])
  }

  @Test
  func aMoveToTheSamePlaceWritesNothing() async throws {
    try seed(
      counter(-1, "Coffee", position: 1),
      counter(-2, "Tea", position: 2)
    )
    let store = makeStore()
    try await store.state.$counters.load()

    await store.send(.view(.moved(IndexSet(integer: 0), to: 1)))
    await store.finish()

    #expect(try all() == [counter(-1, "Coffee", position: 1), counter(-2, "Tea", position: 2)])
  }

  @Test
  func aMovedCounterKeepsItsPlaceAfterAReopen() async throws {
    let url = try temporaryFolder().appending(component: CounterDatabase.path)
    let file = try openFile(at: url)
    let seeded = [counter(-1, "Coffee", position: 1), counter(-2, "Tea", position: 2)]
    try await file.write { db in
      try Counter.insert { seeded }.execute(db)
    }
    let store = makeStore(database: file)
    try await store.state.$counters.load()

    await store.send(.view(.moved(IndexSet(integer: 1), to: 0)))
    await store.finish()
    try checkpointAndClose(file)

    let reopened = try openFile(at: url)
    var tea = counter(-2, "Tea", position: 0)
    tea.updatedAt = now
    #expect(
      try await reopened.read { try Counter.listed.fetchAll($0) } == [
        tea, counter(-1, "Coffee", position: 1),
      ]
    )
  }
}
