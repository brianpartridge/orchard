import ComposableArchitecture
import Foundation
import SQLiteData
import Testing

@testable import CounterApplet

@MainActor
@Suite
struct CounterListTests {
  let created = Date(timeIntervalSince1970: 1_796_000_000)
  let now = Date(timeIntervalSince1970: 1_796_200_000)
  let database: DatabaseQueue

  init() throws {
    database = try migratedDatabase()
  }

  func seed(_ counters: Counter...) throws {
    try database.write { db in
      try Counter.insert { counters }.execute(db)
    }
  }

  func counter(_ id: Int, _ title: String, count: Int = 0, position: Double) -> Counter {
    Counter(
      id: UUID(id),
      title: title,
      count: count,
      position: position,
      createdAt: created,
      updatedAt: created
    )
  }

  func makeStore() -> TestStoreOf<RootFeature> {
    withDependencies {
      $0.defaultDatabase = database
    } operation: {
      TestStore(initialState: RootFeature.State(databaseStatus: .open)) {
        RootFeature()
      } withDependencies: { [database, now] in
        $0.defaultDatabase = database
        $0.date.now = now
      }
    }
  }

  func all() throws -> [Counter] {
    try database.read { try Counter.order(by: \.position).fetchAll($0) }
  }

  @Test
  func theListShowsTheCountersInOrder() async throws {
    try seed(
      counter(-2, "Tea", count: 7, position: 2),
      counter(-1, "Coffee", count: 4, position: 1)
    )
    let store = makeStore()

    try await store.state.$counters.load()

    #expect(
      store.state.counters == [
        counter(-1, "Coffee", count: 4, position: 1),
        counter(-2, "Tea", count: 7, position: 2),
      ]
    )
  }

  @Test
  func incrementRaisesTheCount() async throws {
    try seed(
      counter(-1, "Coffee", count: 4, position: 1),
      counter(-2, "Tea", count: 7, position: 2)
    )
    let store = makeStore()

    await store.send(.view(.incrementButtonTapped(UUID(-1))))
    await store.finish()
    try await store.state.$counters.load()

    var coffee = counter(-1, "Coffee", count: 5, position: 1)
    coffee.updatedAt = now
    #expect(try all() == [coffee, counter(-2, "Tea", count: 7, position: 2)])
    #expect(store.state.counters == [coffee, counter(-2, "Tea", count: 7, position: 2)])
  }

  @Test
  func decrementGoesBelowZero() async throws {
    try seed(counter(-1, "Coffee", count: 0, position: 1))
    let store = makeStore()

    await store.send(.view(.decrementButtonTapped(UUID(-1))))
    await store.finish()

    var coffee = counter(-1, "Coffee", count: -1, position: 1)
    coffee.updatedAt = now
    #expect(try all() == [coffee])
  }

  @Test
  func buttonsTurnOffAtTheLimits() async throws {
    try seed(
      counter(-1, "Steps", count: .max, position: 1),
      counter(-2, "Debt", count: .min, position: 2),
      counter(-3, "Coffee", count: 0, position: 3)
    )
    let store = makeStore()
    try await store.state.$counters.load()

    let steps = try #require(store.state.counters.first { $0.id == UUID(-1) })
    let debt = try #require(store.state.counters.first { $0.id == UUID(-2) })
    let coffee = try #require(store.state.counters.first { $0.id == UUID(-3) })
    #expect(!steps.canIncrement)
    #expect(steps.canDecrement)
    #expect(debt.canIncrement)
    #expect(!debt.canDecrement)
    #expect(coffee.canIncrement)
    #expect(coffee.canDecrement)
  }

  @Test
  func incrementAtTheLargestNumberChangesNothing() async throws {
    try seed(counter(-1, "Steps", count: .max, position: 1))
    let store = makeStore()

    await store.send(.view(.incrementButtonTapped(UUID(-1))))
    await store.finish()

    #expect(try all() == [counter(-1, "Steps", count: .max, position: 1)])
  }

  @Test
  func decrementAtTheSmallestNumberChangesNothing() async throws {
    try seed(counter(-1, "Debt", count: .min, position: 1))
    let store = makeStore()

    await store.send(.view(.decrementButtonTapped(UUID(-1))))
    await store.finish()

    #expect(try all() == [counter(-1, "Debt", count: .min, position: 1)])
  }

  @Test
  func theCountSurvivesAReopen() async throws {
    let url = try temporaryFolder().appending(component: CounterDatabase.path)
    let file = try openFile(at: url)
    let seeded = counter(-1, "Coffee", count: 4, position: 1)
    try await file.write { db in
      try Counter.insert { seeded }.execute(db)
    }
    let store = withDependencies {
      $0.defaultDatabase = file
    } operation: {
      TestStore(initialState: RootFeature.State(databaseStatus: .open)) {
        RootFeature()
      } withDependencies: { [file, now] in
        $0.defaultDatabase = file
        $0.date.now = now
      }
    }

    await store.send(.view(.incrementButtonTapped(UUID(-1))))
    await store.finish()
    try checkpointAndClose(file)

    let reopened = try openFile(at: url)
    var coffee = counter(-1, "Coffee", count: 5, position: 1)
    coffee.updatedAt = now
    #expect(try await reopened.read { try Counter.fetchAll($0) } == [coffee])
  }

  @Test
  func scrollingClearsTheTarget() async throws {
    try seed(counter(-1, "Coffee", count: 4, position: 1))
    let store = makeStore()
    await store.send(.linkedCounterFound(UUID(-1))) {
      $0.scrollTarget = UUID(-1)
    }

    await store.send(.view(.scrolledToTarget)) {
      $0.scrollTarget = nil
    }
  }
}
