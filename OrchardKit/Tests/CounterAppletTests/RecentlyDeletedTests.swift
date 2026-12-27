import ComposableArchitecture
import Foundation
import SQLiteData
import Testing

@testable import CounterApplet

@MainActor
@Suite
struct RecentlyDeletedTests: CounterScreenTests {
  let created = Date(timeIntervalSince1970: 1_796_000_000)
  let now = Date(timeIntervalSince1970: 1_796_200_000)
  let database: DatabaseQueue

  init() throws {
    database = try migratedDatabase()
  }

  @Test
  func deleteSetsDeletedAt() async throws {
    try seed(
      counter(-1, "Coffee", count: 4, position: 1),
      counter(-2, "Tea", count: 7, position: 2)
    )
    let store = makeStore()
    try await store.state.$counters.load()

    await store.send(.view(.deleteButtonTapped(UUID(-1))))
    await store.finish()
    try await store.state.$counters.load()

    var coffee = counter(-1, "Coffee", count: 4, position: 1, deletedAt: now)
    coffee.updatedAt = now
    #expect(try all() == [coffee, counter(-2, "Tea", count: 7, position: 2)])
    #expect(store.state.counters == [counter(-2, "Tea", count: 7, position: 2)])
  }

  @Test
  func deletingTwiceKeepsTheFirstDate() async throws {
    let deleted = counter(-1, "Coffee", count: 4, position: 1, deletedAt: created)
    try seed(deleted)
    let store = makeStore()

    await store.send(.view(.deleteButtonTapped(UUID(-1))))
    await store.finish()

    #expect(try all() == [deleted])
  }

  @Test
  func theTrashButtonOpensRecentlyDeleted() async throws {
    let store = makeStore()

    await store.send(.view(.recentlyDeletedButtonTapped)) {
      $0.recentlyDeleted = RecentlyDeletedFeature.State()
    }
  }

  @Test
  func theTrashButtonDoesNothingWhenTheDataDidNotOpen() async throws {
    let store = makeStore(databaseStatus: .unavailable)

    await store.send(.view(.recentlyDeletedButtonTapped))
  }

  @Test
  func restoreKeepsTheCount() async throws {
    try seed(
      counter(-1, "Coffee", count: 4, position: 1, deletedAt: created),
      counter(-2, "Tea", count: 7, position: 2)
    )
    let store = makeRecentlyDeletedStore()
    try await store.state.$counters.load()

    await store.send(.view(.restoreButtonTapped(UUID(-1))))
    await store.finish()
    try await store.state.$counters.load()

    var coffee = counter(-1, "Coffee", count: 4, position: 1)
    coffee.updatedAt = now
    #expect(try all() == [coffee, counter(-2, "Tea", count: 7, position: 2)])
    #expect(store.state.counters == [])
    #expect(
      try await database.read { try Counter.listed.fetchAll($0) } == [
        coffee, counter(-2, "Tea", count: 7, position: 2),
      ]
    )
  }

  @Test
  func restoreLeavesAListedCounterAlone() async throws {
    try seed(counter(-1, "Coffee", count: 4, position: 1))
    let store = makeRecentlyDeletedStore()

    await store.send(.view(.restoreButtonTapped(UUID(-1))))
    await store.finish()

    #expect(try all() == [counter(-1, "Coffee", count: 4, position: 1)])
  }

  @Test
  func newestDeletionIsFirst() async throws {
    try seed(
      counter(-1, "Coffee", count: 4, position: 1, deletedAt: created),
      counter(-2, "Tea", count: 7, position: 2),
      counter(-3, "Water", count: 2, position: 3, deletedAt: created.addingTimeInterval(60))
    )
    let store = makeRecentlyDeletedStore()

    try await store.state.$counters.load()

    #expect(
      store.state.counters == [
        counter(-3, "Water", count: 2, position: 3, deletedAt: created.addingTimeInterval(60)),
        counter(-1, "Coffee", count: 4, position: 1, deletedAt: created),
      ]
    )
  }

  @Test
  func theIDDecidesBetweenTwoDeletedAtTheSameTime() async throws {
    // Coffee goes in last, so SQLite's own order on a tie would put it after Tea.
    try seed(
      counter(-2, "Tea", count: 7, position: 2, deletedAt: created),
      counter(-1, "Coffee", count: 4, position: 1, deletedAt: created)
    )
    let store = makeRecentlyDeletedStore()

    try await store.state.$counters.load()

    #expect(
      store.state.counters == [
        counter(-1, "Coffee", count: 4, position: 1, deletedAt: created),
        counter(-2, "Tea", count: 7, position: 2, deletedAt: created),
      ]
    )
  }

  /// A Recently Deleted store with the time ``now``.
  private func makeRecentlyDeletedStore() -> TestStoreOf<RecentlyDeletedFeature> {
    withDependencies {
      $0.defaultDatabase = database
    } operation: {
      TestStore(initialState: RecentlyDeletedFeature.State()) {
        RecentlyDeletedFeature()
      } withDependencies: { [database, now] in
        $0.defaultDatabase = database
        $0.date.now = now
      }
    }
  }
}
