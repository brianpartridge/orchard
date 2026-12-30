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
    HistoryFeature.Entry(
      id: .day(UUID(id)),
      day: day(date),
      quote: self.quote(quote ?? id),
      isFavorite: isFavorite
    )
  }

  /// What Favorites shows for `quote(quote)`, with the newest date of its favorites.
  func favoriteEntry(quote: Int, _ date: String) -> HistoryFeature.Entry {
    HistoryFeature.Entry(
      id: .favorite(quoteID: "quote-\(quote)"),
      day: day(date),
      quote: self.quote(quote),
      isFavorite: true
    )
  }

  /// A favorite of the quote `quoteID` on `date`, deleted when `isDeleted` is true.
  func favorite(
    _ id: Int,
    quoteID: String,
    date: String = "2026-12-01",
    isDeleted: Bool = false
  ) throws -> Favorite {
    Favorite(
      id: UUID(100 + id),
      quoteID: quoteID,
      date: date,
      createdAt: try .utc("\(date)T13:05:00.000"),
      updatedAt: try .utc("\(date)T13:05:00.000"),
      deletedAt: isDeleted ? try .utc("2026-12-11T13:05:00.000") : nil
    )
  }

  /// A favorite of `quote(quote)` on `date`, deleted when `isDeleted` is true.
  func favorite(_ id: Int, quote: Int, date: String = "2026-12-01", isDeleted: Bool = false) throws
    -> Favorite
  {
    try favorite(id, quoteID: "quote-\(quote)", date: date, isDeleted: isDeleted)
  }

  func seed(_ deliveries: Delivery...) throws {
    try database.write { db in
      try Delivery.insert { deliveries }.execute(db)
    }
  }

  func seed(_ favorites: Favorite...) throws {
    try database.write { db in
      try Favorite.insert { favorites }.execute(db)
    }
  }

  func storedFavorites() throws -> [Favorite] {
    try database.read { try Favorite.order(by: \.id).fetchAll($0) }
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
  func favoritesListEachQuoteOnce() async throws {
    // The quote of 9 December comes back on 11 December, and each day made it
    // a favorite, so it has two rows. Quote 2 was a favorite and is not any more.
    try seed(
      try delivery(1, "2026-12-09"),
      try delivery(2, "2026-12-10"),
      try delivery(3, "2026-12-11", quote: 1)
    )
    let favorites = [
      try favorite(1, quote: 1, date: "2026-12-09"),
      try favorite(2, quote: 1, date: "2026-12-11"),
      try favorite(3, quote: 2, date: "2026-12-10", isDeleted: true),
    ]
    try seed(favorites[0], favorites[1], favorites[2])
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
    // One row for the quote, with the newest date of its rows.
    await store.receive(\.loaded) {
      $0.entries = [self.favoriteEntry(quote: 1, "2026-12-11")]
      $0.entriesAreFavoritesOnly = true
    }

    // All still lists each day.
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
    #expect(try storedFavorites() == favorites)
  }

  @Test
  func favoritesAreNewestFirst() async throws {
    // Quotes 1 and 2 have the same date, so the quote id decides. The newest
    // row of quote 4 is deleted, so its live row gives its date.
    try seed(
      try favorite(1, quote: 2, date: "2026-12-05"),
      try favorite(2, quote: 1, date: "2026-12-05"),
      try favorite(3, quote: 3, date: "2026-12-08"),
      try favorite(4, quote: 4, date: "2026-12-03"),
      try favorite(5, quote: 4, date: "2026-12-10", isDeleted: true)
    )
    let store = makeStore()

    await store.send(.view(.favoritesOnlyChanged(true))) {
      $0.isFavoritesOnly = true
    }
    await store.receive(\.loaded) {
      $0.entries = [
        self.favoriteEntry(quote: 3, "2026-12-08"),
        self.favoriteEntry(quote: 1, "2026-12-05"),
        self.favoriteEntry(quote: 2, "2026-12-05"),
        self.favoriteEntry(quote: 4, "2026-12-03"),
      ]
      $0.entriesAreFavoritesOnly = true
    }
  }

  @Test
  func aFavoriteWithNoDayHereIsListed() async throws {
    // Another device, a day ahead, made quote 5 a favorite. This device never delivered it.
    try seed(try delivery(1, "2026-12-11"))
    try seed(try favorite(1, quote: 5, date: "2026-12-12"))
    let store = makeStore()

    await store.send(.view(.favoritesOnlyChanged(true))) {
      $0.isFavoritesOnly = true
    }
    await store.receive(\.loaded) {
      $0.entries = [self.favoriteEntry(quote: 5, "2026-12-12")]
      $0.entriesAreFavoritesOnly = true
    }
  }

  @Test
  func anUnknownQuoteIsLeftOutAndKept() async throws {
    // A newer build on another device has a quote that this build does not.
    let favorites = [
      try favorite(1, quoteID: "quote-from-a-newer-build", date: "2026-12-10"),
      try favorite(2, quote: 2, date: "2026-12-09"),
    ]
    try seed(favorites[0], favorites[1])
    let store = makeStore()

    await store.send(.view(.favoritesOnlyChanged(true))) {
      $0.isFavoritesOnly = true
    }
    await store.receive(\.loaded) {
      $0.entries = [self.favoriteEntry(quote: 2, "2026-12-09")]
      $0.entriesAreFavoritesOnly = true
    }

    #expect(try storedFavorites() == favorites)
  }

  @Test
  func theFilterWithNoFavoritesHasItsOwnEmptyState() async throws {
    // The day's quote was a favorite, and is not any more.
    try seed(try delivery(1, "2026-12-11"))
    try seed(try favorite(1, quote: 1, date: "2026-12-11", isDeleted: true))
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

    await store.send(.history(.view(.entryTapped(.day(UUID(1))))))
    await store.receive(\.history.delegate.dayTapped) {
      $0.destination = nil
      $0.today.linkedDay = .day(self.day("2026-12-09"))
    }
    await store.receive(\.today.linkedDayChanged)
    await store.receive(\.today.loaded) {
      $0.today.page = TodayFeature.Page(
        day: self.day("2026-12-09"),
        isToday: false,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(quote: self.quote(1), isFavorite: false)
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
        history: HistoryFeature.State(entries: [entry(2, "2026-12-11")]),
        today: TodayFeature.State(linkedDay: .day(day("2026-12-09")))
      )
    ) {
      RootFeature()
    } withDependencies: {
      dependencies(&$0)
      $0.keyValueStore = quotesKeyValueStore()
    }

    // A link to today follows today, so Today moves on at midnight.
    await store.send(.history(.view(.entryTapped(.day(UUID(2))))))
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
        entry: TodayFeature.Entry(quote: self.quote(2), isFavorite: false)
      )
    }
  }

  @Test
  func aTapOnAFavoriteOpensItsQuote() async throws {
    // No day of this device has quote 4.
    try seed(try delivery(2, "2026-12-11"))
    try seed(try favorite(1, quote: 4, date: "2026-12-01"))
    let store = TestStore(
      initialState: RootFeature.State(
        databaseStatus: .open,
        destination: .history,
        history: HistoryFeature.State(
          isFavoritesOnly: true,
          entries: [favoriteEntry(quote: 4, "2026-12-01")],
          entriesAreFavoritesOnly: true
        )
      )
    ) {
      RootFeature()
    } withDependencies: {
      dependencies(&$0)
      $0.keyValueStore = quotesKeyValueStore()
    }

    await store.send(.history(.view(.entryTapped(.favorite(quoteID: "quote-4")))))
    await store.receive(\.history.delegate.favoriteTapped) {
      $0.destination = nil
      $0.today.linkedDay = .favorite(quoteID: "quote-4", date: self.day("2026-12-01"))
    }
    await store.receive(\.today.linkedDayChanged)
    await store.receive(\.today.loaded) {
      $0.today.page = TodayFeature.Page(
        day: self.day("2026-12-01"),
        isToday: false,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(quote: self.quote(4), isFavorite: true)
      )
    }

    // Today shows the favorite's date, and makes no row for it.
    #expect(store.state.today.page?.pastDate == (try .utc("2026-12-01T00:00:00.000")))
    #expect(try all() == [try delivery(2, "2026-12-11")])
  }
}
