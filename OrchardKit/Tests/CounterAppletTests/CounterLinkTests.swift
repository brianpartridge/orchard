import AppletKit
import ComposableArchitecture
import Foundation
import SQLiteData
import Testing

@testable import CounterApplet

@MainActor
@Suite
struct CounterLinkTests {
  let created = Date(timeIntervalSince1970: 1_796_000_000)
  let now = Date(timeIntervalSince1970: 1_796_200_000)
  let database: DatabaseQueue
  let reports = LockIsolated(0)

  init() throws {
    database = try migratedDatabase()
  }

  func seed(_ counters: Counter...) throws {
    try database.write { db in
      try Counter.insert { counters }.execute(db)
    }
  }

  func counter(
    _ id: Int,
    _ title: String,
    count: Int = 0,
    position: Double,
    deletedAt: Date? = nil
  ) -> Counter {
    Counter(
      id: UUID(id),
      title: title,
      count: count,
      position: position,
      createdAt: created,
      updatedAt: created,
      deletedAt: deletedAt
    )
  }

  func makeStore(databaseStatus: CounterDatabaseStatus = .open) -> TestStoreOf<RootFeature> {
    withDependencies {
      $0.defaultDatabase = database
    } operation: {
      TestStore(initialState: RootFeature.State(databaseStatus: databaseStatus)) {
        RootFeature()
      } withDependencies: { [database, reports, now] in
        $0.defaultDatabase = database
        $0.uuid = .incrementing
        $0.date.now = now
        $0.appletContext.reportUnrecognizedLink = { reports.withValue { $0 += 1 } }
      }
    }
  }

  func all() throws -> [Counter] {
    try database.read { try Counter.order(by: \.position).fetchAll($0) }
  }

  @Test
  func newAddsACounter() async throws {
    try seed(counter(-1, "Tea", count: 3, position: 1))
    let store = makeStore()

    await store.send(.open(.new(title: "Coffee")))
    await store.finish()

    #expect(
      try all() == [
        counter(-1, "Tea", count: 3, position: 1),
        Counter(id: UUID(0), title: "Coffee", position: 2, createdAt: now, updatedAt: now),
      ]
    )
    #expect(reports.value == 0)
  }

  @Test
  func newWithNoTitleOpensTheSheet() async throws {
    let store = makeStore()

    await store.send(.open(.new(title: nil))) {
      $0.edit = EditFeature.State()
    }
    await store.finish()

    #expect(try all() == [])
    #expect(reports.value == 0)
  }

  @Test
  func incrementAddsOne() async throws {
    try seed(
      counter(-1, "Coffee", count: 4, position: 1),
      counter(-2, "Tea", count: 7, position: 2)
    )
    let store = makeStore()

    await store.send(.open(.increment(UUID(-1))))
    await store.finish()

    var coffee = counter(-1, "Coffee", count: 5, position: 1)
    coffee.updatedAt = now
    #expect(try all() == [coffee, counter(-2, "Tea", count: 7, position: 2)])
    #expect(reports.value == 0)
  }

  @Test
  func decrementSubtractsOne() async throws {
    try seed(
      counter(-1, "Coffee", count: 0, position: 1),
      counter(-2, "Tea", count: 7, position: 2)
    )
    let store = makeStore()

    await store.send(.open(.decrement(UUID(-1))))
    await store.finish()

    var coffee = counter(-1, "Coffee", count: -1, position: 1)
    coffee.updatedAt = now
    #expect(try all() == [coffee, counter(-2, "Tea", count: 7, position: 2)])
    #expect(reports.value == 0)
  }

  @Test
  func aKnownIDScrollsToItsCounter() async throws {
    try seed(counter(-1, "Coffee", count: 4, position: 1))
    let store = makeStore()

    await store.send(.open(.counter(UUID(-1))))
    await store.receive(\.linkedCounterFound) {
      $0.scrollTarget = UUID(-1)
    }

    #expect(try all() == [counter(-1, "Coffee", count: 4, position: 1)])
    #expect(reports.value == 0)
  }

  @Test(arguments: [
    CounterRoute.counter(UUID(-9)),
    .increment(UUID(-9)),
    .decrement(UUID(-9)),
  ])
  func anUnknownIDShowsTheBanner(route: CounterRoute) async throws {
    try seed(counter(-1, "Coffee", count: 4, position: 1))
    let store = makeStore()

    await store.send(.open(route))
    await store.finish()

    #expect(try all() == [counter(-1, "Coffee", count: 4, position: 1)])
    #expect(reports.value == 1)
  }

  @Test(arguments: [
    CounterRoute.counter(UUID(-1)),
    .increment(UUID(-1)),
    .decrement(UUID(-1)),
  ])
  func aDeletedIDShowsTheBanner(route: CounterRoute) async throws {
    try seed(counter(-1, "Old", count: 4, position: 1, deletedAt: created))
    let store = makeStore()

    await store.send(.open(route))
    await store.finish()

    #expect(try all() == [counter(-1, "Old", count: 4, position: 1, deletedAt: created)])
    #expect(reports.value == 1)
  }

  @Test
  func incrementStopsAtTheLargestNumber() async throws {
    try seed(counter(-1, "Steps", count: .max, position: 1))
    let store = makeStore()

    await store.send(.open(.increment(UUID(-1))))
    await store.finish()

    #expect(try all() == [counter(-1, "Steps", count: .max, position: 1)])
    #expect(reports.value == 0)
  }

  @Test
  func decrementStopsAtTheSmallestNumber() async throws {
    try seed(counter(-1, "Debt", count: .min, position: 1))
    let store = makeStore()

    await store.send(.open(.decrement(UUID(-1))))
    await store.finish()

    #expect(try all() == [counter(-1, "Debt", count: .min, position: 1)])
    #expect(reports.value == 0)
  }

  @Test(arguments: [
    CounterRoute.new(title: "Coffee"),
    .new(title: nil),
    .counter(UUID(-1)),
    .increment(UUID(-1)),
    .decrement(UUID(-1)),
  ])
  func aLinkChangesNothingWhenTheDataIsUnavailable(route: CounterRoute) async throws {
    try seed(counter(-1, "Coffee", count: 4, position: 1))
    let store = makeStore(databaseStatus: .unavailable)

    await store.send(.open(route))
    await store.finish()

    #expect(try all() == [counter(-1, "Coffee", count: 4, position: 1)])
    #expect(reports.value == 0)
  }

  @Test
  func aNewCounterFromALinkShowsInTheList() async throws {
    try seed(
      counter(-1, "Coffee", position: 1),
      counter(-2, "Old", position: 2, deletedAt: created)
    )
    let store = makeStore()
    try await store.state.$counters.load()
    #expect(store.state.counters == [counter(-1, "Coffee", position: 1)])

    await store.send(.open(.new(title: "Tea")))
    await store.finish()
    try await store.state.$counters.load()

    #expect(
      store.state.counters == [
        counter(-1, "Coffee", position: 1),
        Counter(id: UUID(0), title: "Tea", position: 3, createdAt: now, updatedAt: now),
      ]
    )
  }
}
