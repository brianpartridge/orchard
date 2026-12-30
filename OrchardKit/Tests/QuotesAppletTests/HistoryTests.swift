import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import Testing

@testable import QuotesApplet

@MainActor
@Suite
struct HistoryTests {
  let newYork = TimeZone(identifier: "America/New_York")!
  let database: DatabaseQueue
  let clock = TestClock()
  /// The clock's start, which is `lateEvening`.
  let clockStart: TestClock<Duration>.Instant
  let timeZoneChanges = AsyncStream.makeStream(of: Void.self)
  /// 23:00 on 11 December in New York.
  let lateEvening: Date

  init() throws {
    database = try migratedDatabase()
    lateEvening = try .utc("2026-12-12T04:00:00.000")
    clockStart = clock.now
  }

  /// The device's time: `lateEvening`, moved on with the clock.
  var deviceTime: DateGenerator {
    DateGenerator { [clock, clockStart, lateEvening] in
      lateEvening.addingTimeInterval(TimeInterval(clockStart.duration(to: clock.now).components.seconds))
    }
  }

  /// The quote of the row `delivery(id, date)`. The quote provider calls it off the main actor.
  nonisolated func quote(_ id: Int) -> Quote {
    Quote(
      id: "quote-\(id)",
      text: "Quote \(id)",
      author: "Author \(id)",
      work: "Work \(id)",
      year: 1900,
      source: ""
    )
  }

  func day(_ text: String) -> QuoteDay {
    QuoteDay(text)!
  }

  /// The row of `date`, with the quote `quote(quote)`, or `quote(id)` by default.
  func delivery(_ id: Int, _ date: String, quote: Int? = nil) throws -> Delivery {
    Delivery(
      id: UUID(id),
      date: date,
      quoteID: "quote-\(quote ?? id)",
      scheduledAt: try .utc("\(date)T13:00:00.000")
    )
  }

  /// What History shows for the row `delivery(id, date, quote: quote)`.
  func entry(_ id: Int, _ date: String, quote: Int? = nil, isFavorite: Bool = false) -> HistoryFeature.Entry {
    HistoryFeature.Entry(id: UUID(id), day: day(date), quote: self.quote(quote ?? id), isFavorite: isFavorite)
  }

  /// A favorite of `quote(quote)`, deleted when `isDeleted` is true.
  func favorite(_ id: Int, quote: Int, isDeleted: Bool = false) throws -> Favorite {
    Favorite(
      id: UUID(100 + id),
      quoteID: "quote-\(quote)",
      date: "2026-12-01",
      createdAt: try .utc("2026-12-01T13:05:00.000"),
      updatedAt: try .utc("2026-12-01T13:05:00.000"),
      deletedAt: isDeleted ? try .utc("2026-12-02T13:05:00.000") : nil
    )
  }

  func seed(_ deliveries: Delivery...) throws {
    try database.write { db in
      try Delivery.insert { deliveries }.execute(db)
    }
  }

  func all() throws -> [Delivery] {
    try database.read { try Delivery.order(by: \.date).fetchAll($0) }
  }

  func dependencies(_ values: inout DependencyValues) {
    values.defaultDatabase = database
    values.continuousClock = clock
    values.date = deviceTime
    values.timeZoneChanges.changes = { [stream = timeZoneChanges.stream] in stream }
    values.calendar = Calendar(identifier: .gregorian)
    values.timeZone = newYork
    values.quoteProvider.quotes = { [quote] in (1...6).map(quote) }
  }

  func makeStore(
    _ state: HistoryFeature.State = HistoryFeature.State(),
    database: DatabaseQueue? = nil
  ) -> TestStoreOf<HistoryFeature> {
    TestStore(initialState: state) {
      HistoryFeature()
    } withDependencies: {
      dependencies(&$0)
      if let database { $0.defaultDatabase = database }
    }
  }

  @Test
  func newestIsFirst() async throws {
    try seed(try delivery(2, "2026-12-10"), try delivery(3, "2026-12-11"), try delivery(1, "2026-12-09"))
    let store = makeStore()

    let task = await store.send(.view(.task))
    await store.receive(\.loaded) {
      $0.entries = [self.entry(3, "2026-12-11"), self.entry(2, "2026-12-10"), self.entry(1, "2026-12-09")]
    }
    await task.cancel()
  }

  @Test
  func hidesFutureDays() async throws {
    // The window of notifications already has the rows of the next days.
    try seed(try delivery(1, "2026-12-11"), try delivery(2, "2026-12-12"), try delivery(3, "2026-12-13"))
    let store = makeStore()

    let task = await store.send(.view(.task))
    await store.receive(\.loaded) {
      $0.entries = [self.entry(1, "2026-12-11")]
    }
    await task.cancel()
  }

  @Test
  func theNextDayRefreshesTheList() async throws {
    try seed(try delivery(1, "2026-12-11"), try delivery(2, "2026-12-12"))
    let store = makeStore()
    let task = await store.send(.view(.task))
    await store.receive(\.loaded) {
      $0.entries = [self.entry(1, "2026-12-11")]
    }

    // Midnight in New York is one hour later.
    await clock.advance(by: .seconds(3_599))
    await clock.advance(by: .seconds(1))
    await store.receive(\.dayEnded)
    await store.receive(\.loaded) {
      $0.entries = [self.entry(2, "2026-12-12"), self.entry(1, "2026-12-11")]
    }
    await task.cancel()
  }

  @Test
  func aTimeZoneChangeRefreshesTheList() async throws {
    try seed(try delivery(1, "2026-12-11"), try delivery(2, "2026-12-12"))
    let store = makeStore()
    let task = await store.send(.view(.task))
    await store.receive(\.loaded) {
      $0.entries = [self.entry(1, "2026-12-11")]
    }

    // In London it is already 04:00 on 12 December.
    store.dependencies.timeZone = TimeZone(identifier: "Europe/London")!
    timeZoneChanges.continuation.yield()
    await store.receive(\.timeZoneChanged)
    await store.receive(\.loaded) {
      $0.entries = [self.entry(2, "2026-12-12"), self.entry(1, "2026-12-11")]
    }
    await task.cancel()
  }

  @Test
  func theForegroundRefreshesTheList() async throws {
    try seed(try delivery(1, "2026-12-11"))
    let store = makeStore(HistoryFeature.State(entries: []))

    await store.send(.view(.scenePhaseChanged(.background)))
    await store.send(.view(.scenePhaseChanged(.active)))
    await store.receive(\.loaded) {
      $0.entries = [self.entry(1, "2026-12-11")]
    }
  }

  @Test
  func theFilterShowsDaysWithAFavoriteQuote() async throws {
    // The quote of 9 December comes back on 11 December. Quote 2 was a
    // favorite and is not any more. Quote 4 is a favorite on a future day.
    try seed(
      try delivery(1, "2026-12-09"),
      try delivery(2, "2026-12-10"),
      try delivery(3, "2026-12-11", quote: 1),
      try delivery(4, "2026-12-12")
    )
    let favorites = [
      try favorite(1, quote: 1),
      try favorite(2, quote: 2, isDeleted: true),
      try favorite(3, quote: 4),
    ]
    try await database.write { db in try Favorite.insert { favorites }.execute(db) }
    let store = makeStore(
      HistoryFeature.State(
        entries: [
          entry(3, "2026-12-11", quote: 1, isFavorite: true), entry(2, "2026-12-10"),
          entry(1, "2026-12-09", isFavorite: true),
        ]
      )
    )

    await store.send(.view(.favoritesOnlyChanged(true))) {
      $0.isFavoritesOnly = true
    }
    // Each day of a favorite quote shows. A future day stays hidden.
    await store.receive(\.loaded) {
      $0.entries = [
        self.entry(3, "2026-12-11", quote: 1, isFavorite: true),
        self.entry(1, "2026-12-09", isFavorite: true),
      ]
      $0.entriesAreFavoritesOnly = true
    }

    await store.send(.view(.favoritesOnlyChanged(false))) {
      $0.isFavoritesOnly = false
    }
    await store.receive(\.loaded) {
      $0.entries = [
        self.entry(3, "2026-12-11", quote: 1, isFavorite: true), self.entry(2, "2026-12-10"),
        self.entry(1, "2026-12-09", isFavorite: true),
      ]
      $0.entriesAreFavoritesOnly = false
    }

    // The filter only reads.
    let stored = try await database.read { try Favorite.order(by: \.id).fetchAll($0) }
    #expect(stored == favorites)
  }

  @Test
  func theFilterWithNoFavoritesHasItsOwnEmptyState() async throws {
    try seed(try delivery(1, "2026-12-11"))
    let store = makeStore(HistoryFeature.State(entries: [entry(1, "2026-12-11")]))
    #expect(store.state.emptyState == nil)

    await store.send(.view(.favoritesOnlyChanged(true))) {
      $0.isFavoritesOnly = true
    }
    // The list of every day stays while the favorites load, so it is not empty yet.
    #expect(store.state.emptyState == nil)
    await store.receive(\.loaded) {
      $0.entries = []
      $0.entriesAreFavoritesOnly = true
    }

    #expect(store.state.emptyState == .noFavorites)
  }

  @Test
  func noDaysYetHasItsOwnEmptyState() async throws {
    let store = makeStore()
    #expect(store.state.emptyState == nil)

    let task = await store.send(.view(.task))
    await store.receive(\.loaded) {
      $0.entries = []
    }
    await task.cancel()

    #expect(store.state.emptyState == .noDays)
  }

  @Test
  func aFailedLoadKeepsTheListAndItsFilter() async throws {
    // A database with no tables, so every read fails.
    let store = makeStore(
      HistoryFeature.State(entries: [entry(1, "2026-12-11")]),
      database: try DatabaseQueue()
    )

    await store.send(.view(.favoritesOnlyChanged(true))) {
      $0.isFavoritesOnly = true
    }
    // The list of every day stays, so the filter goes back to All.
    await store.receive(\.loadFailed) {
      $0.isFavoritesOnly = false
    }
  }

  @Test
  func aFailedReloadKeepsTheList() async throws {
    let store = makeStore(
      HistoryFeature.State(
        isFavoritesOnly: true,
        entries: [entry(1, "2026-12-11", isFavorite: true)],
        entriesAreFavoritesOnly: true
      ),
      database: try DatabaseQueue()
    )

    await store.send(.view(.scenePhaseChanged(.active)))
    await store.receive(\.loadFailed)
  }

  @Test
  func aFailedFirstLoadStopsTheSpinner() async throws {
    let store = makeStore(HistoryFeature.State(isFavoritesOnly: true), database: try DatabaseQueue())

    let task = await store.send(.view(.task))
    await store.receive(\.loadFailed) {
      $0.entries = []
      $0.entriesAreFavoritesOnly = true
    }
    await task.cancel()
  }

  @Test
  func aTapOpensTheDay() async throws {
    try seed(try delivery(1, "2026-12-09"), try delivery(2, "2026-12-11"))
    let store = TestStore(
      initialState: RootFeature.State(
        databaseStatus: .open,
        destination: .history,
        history: HistoryFeature.State(entries: [entry(2, "2026-12-11"), entry(1, "2026-12-09")])
      )
    ) {
      RootFeature()
    } withDependencies: {
      dependencies(&$0)
      $0.keyValueStore = quotesKeyValueStore()
    }

    await store.send(.history(.view(.dayTapped(day("2026-12-09")))))
    await store.receive(\.history.delegate.dayTapped) {
      $0.destination = nil
      $0.today.linkedDay = self.day("2026-12-09")
    }
    await store.receive(\.today.linkedDayChanged)
    await store.receive(\.today.loaded) {
      $0.today.page = TodayFeature.Page(
        day: self.day("2026-12-09"),
        isToday: false,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(deliveryID: UUID(1), quote: self.quote(1), isFavorite: false)
      )
    }

    // A tap only reads.
    #expect(try all() == [try delivery(1, "2026-12-09"), try delivery(2, "2026-12-11")])
  }

  @Test
  func aTapOnTodayFollowsToday() async throws {
    try seed(try delivery(2, "2026-12-11"))
    let store = TestStore(
      initialState: RootFeature.State(
        databaseStatus: .open,
        destination: .history,
        today: TodayFeature.State(linkedDay: day("2026-12-09"))
      )
    ) {
      RootFeature()
    } withDependencies: {
      dependencies(&$0)
      $0.keyValueStore = quotesKeyValueStore()
    }

    // A link to today follows today, so Today moves on at midnight.
    await store.send(.history(.view(.dayTapped(day("2026-12-11")))))
    await store.receive(\.history.delegate.dayTapped) {
      $0.destination = nil
      $0.today.linkedDay = nil
    }
    await store.receive(\.today.linkedDayChanged)
    await store.receive(\.today.loaded) {
      $0.today.page = TodayFeature.Page(
        day: self.day("2026-12-11"),
        isToday: true,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(deliveryID: UUID(2), quote: self.quote(2), isFavorite: false)
      )
    }
  }
}
