import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import Testing

@testable import QuotesApplet

@MainActor
@Suite
struct TodayTests {
  let newYork = TimeZone(identifier: "America/New_York")!
  let database: DatabaseQueue
  let suite = quotesKeyValueStore()
  let clock = TestClock()
  /// The clock's start, which is `lateEvening`.
  let clockStart: TestClock<Duration>.Instant
  /// How far the device's time is ahead of the clock, such as after the
  /// device slept and the clock's waits ended late.
  let lateness = LockIsolated(Duration.zero)
  let timeZoneChanges = AsyncStream.makeStream(of: Void.self)
  let uuid = UUIDGenerator.incrementing
  /// 23:00 on 11 December in New York.
  let lateEvening: Date

  let persuasion = Quote(
    id: "austen-persuasion-01",
    text: "We none of us expect to be in smooth water all our days.",
    author: "Jane Austen",
    work: "Persuasion",
    year: 1817,
    source: "https://www.gutenberg.org/ebooks/105.html.images"
  )
  let copperfield = Quote(
    id: "dickens-copperfield-01",
    text: "Procrastination is the thief of time.",
    author: "Charles Dickens",
    work: "David Copperfield",
    year: 1850,
    source: "https://www.gutenberg.org/ebooks/766"
  )

  init() throws {
    database = try migratedDatabase()
    lateEvening = try .utc("2026-12-12T04:00:00.000")
    clockStart = clock.now
  }

  /// The device's time: `lateEvening`, moved on with the clock and by `lateness`.
  var deviceTime: DateGenerator {
    DateGenerator { [clock, clockStart, lateness, lateEvening] in
      let elapsed = clockStart.duration(to: clock.now) + lateness.value
      return lateEvening.addingTimeInterval(TimeInterval(elapsed.components.seconds))
    }
  }

  func makeStore(
    _ state: TodayFeature.State = TodayFeature.State(),
    database: DatabaseQueue? = nil
  ) -> TestStoreOf<TodayFeature> {
    TestStore(initialState: state) {
      TodayFeature()
    } withDependencies: {
      $0.defaultDatabase = database ?? self.database
      $0.keyValueStore = suite
      $0.continuousClock = clock
      $0.date = deviceTime
      $0.timeZoneChanges.changes = { [stream = timeZoneChanges.stream] in stream }
      $0.calendar = Calendar(identifier: .gregorian)
      $0.timeZone = newYork
      $0.uuid = uuid
      $0.quoteProvider.quotes = { [persuasion, copperfield] in [persuasion, copperfield] }
      $0.withRandomNumberGenerator = WithRandomNumberGenerator(SeededGenerator(seed: 0))
    }
  }

  func rows() throws -> [Delivery] {
    try database.read { try Delivery.order(by: \.date).fetchAll($0) }
  }

  func favorites() throws -> [Favorite] {
    try database.read { try Favorite.order(by: \.id).fetchAll($0) }
  }

  func day(_ text: String) -> QuoteDay {
    QuoteDay(text)!
  }

  /// The quote that the seeded shuffle gives `day` when its first round
  /// starts on the day of `lateEvening` in `timeZone`: 11 December in New
  /// York. It uses a suite of its own, so the store's suite still has no
  /// shuffle.
  func quote(of day: String, firstDayIn timeZone: TimeZone? = nil) throws -> Quote {
    let id = try withDependencies {
      $0.keyValueStore = quotesKeyValueStore()
      $0.date.now = lateEvening
      $0.timeZone = timeZone ?? newYork
      $0.quoteProvider.quotes = { [persuasion, copperfield] in [persuasion, copperfield] }
      $0.withRandomNumberGenerator = WithRandomNumberGenerator(SeededGenerator(seed: 0))
    } operation: {
      try QuoteSelection.quoteID(for: self.day(day))
    }
    return try #require([persuasion, copperfield].first { $0.id == id })
  }

  @Test
  func showsTheQuoteForToday() async throws {
    let store = makeStore()

    let task = await store.send(.view(.task))
    let quote = try quote(of: "2026-12-11")
    await store.receive(\.loaded) {
      $0.page = TodayFeature.Page(
        day: self.day("2026-12-11"),
        isToday: true,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(quote: quote, isFavorite: false)
      )
    }
    await task.cancel()

    // The morning quote is off, so Today made the day's row, with that day's 08:00.
    #expect(
      try rows() == [
        Delivery(
          id: UUID(0),
          date: "2026-12-11",
          quoteID: quote.id,
          scheduledAt: try .utc("2026-12-11T13:00:00.000")
        )
      ]
    )
  }

  @Test
  func todayUsesTheRowOfTheScheduler() async throws {
    try suite.set(DeliverySettings(isOn: true), forKey: DeliverySettings.key)
    let row = Delivery(
      id: UUID(7),
      date: "2026-12-11",
      quoteID: copperfield.id,
      scheduledAt: try .utc("2026-12-11T13:00:00.000")
    )
    try await database.write { db in try Delivery.insert { row }.execute(db) }
    let store = makeStore()

    await store.send(.linkedDayChanged)
    await store.receive(\.loaded) {
      $0.page = TodayFeature.Page(
        day: self.day("2026-12-11"),
        isToday: true,
        isMorningQuoteOn: true,
        entry: TodayFeature.Entry(quote: self.copperfield, isFavorite: false)
      )
    }

    #expect(try rows() == [row])
  }

  @Test
  func aFavoriteSavesToTheQuote() async throws {
    let store = makeStore()
    await store.send(.linkedDayChanged)
    let quote = try quote(of: "2026-12-11")
    await store.receive(\.loaded) {
      $0.page = TodayFeature.Page(
        day: self.day("2026-12-11"),
        isToday: true,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(quote: quote, isFavorite: false)
      )
    }
    let days = try rows()

    await store.send(.view(.favoriteButtonTapped)) {
      $0.page?.entry?.isFavorite = true
    }
    await store.finish()
    let added = Favorite(
      id: UUID(1),
      quoteID: quote.id,
      date: "2026-12-11",
      createdAt: lateEvening,
      updatedAt: lateEvening
    )
    #expect(try favorites() == [added])

    // After a relaunch, Today reads the favorite of the quote.
    let relaunched = makeStore()
    await relaunched.send(.linkedDayChanged)
    await relaunched.receive(\.loaded) {
      $0.page = TodayFeature.Page(
        day: self.day("2026-12-11"),
        isToday: true,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(quote: quote, isFavorite: true)
      )
    }

    await relaunched.send(.view(.favoriteButtonTapped)) {
      $0.page?.entry?.isFavorite = false
    }
    await relaunched.finish()
    var removed = added
    removed.deletedAt = lateEvening
    #expect(try favorites() == [removed])
    // The day's row does not change.
    #expect(try rows() == days)
  }

  @Test
  func aFavoriteQuoteHasItsHeartOnALaterDay() async throws {
    let favorite = Favorite(
      id: UUID(5),
      quoteID: copperfield.id,
      date: "2026-12-01",
      createdAt: try .utc("2026-12-01T13:05:00.000"),
      updatedAt: try .utc("2026-12-01T13:05:00.000")
    )
    let today = Delivery(
      id: UUID(7),
      date: "2026-12-11",
      quoteID: copperfield.id,
      scheduledAt: try .utc("2026-12-11T13:00:00.000")
    )
    try await database.write { db in
      try Favorite.insert { favorite }.execute(db)
      try Delivery.insert { today }.execute(db)
    }
    let store = makeStore()

    await store.send(.linkedDayChanged)
    await store.receive(\.loaded) {
      $0.page = TodayFeature.Page(
        day: self.day("2026-12-11"),
        isToday: true,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(quote: self.copperfield, isFavorite: true)
      )
    }

    // A tap removes the favorite of the quote, which another day made.
    await store.send(.view(.favoriteButtonTapped)) {
      $0.page?.entry?.isFavorite = false
    }
    await store.finish()
    var removed = favorite
    removed.updatedAt = lateEvening
    removed.deletedAt = lateEvening
    #expect(try favorites() == [removed])
  }

  @Test
  func shareSendsTheQuoteAndItsAuthor() {
    let entry = TodayFeature.Entry(quote: persuasion, isFavorite: false)

    #expect(entry.shareText == "“We none of us expect to be in smooth water all our days.” — Jane Austen")
  }

  @Test
  func theNextDayShowsTheNextQuote() async throws {
    let store = makeStore()
    let task = await store.send(.view(.task))
    let first = try quote(of: "2026-12-11")
    await store.receive(\.loaded) {
      $0.page = TodayFeature.Page(
        day: self.day("2026-12-11"),
        isToday: true,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(quote: first, isFavorite: false)
      )
    }

    // Midnight in New York is one hour later.
    await clock.advance(by: .seconds(3_599))
    await clock.advance(by: .seconds(1))
    await store.receive(\.dayEnded)
    let second = try quote(of: "2026-12-12")
    await store.receive(\.loaded) {
      $0.page = TodayFeature.Page(
        day: self.day("2026-12-12"),
        isToday: true,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(quote: second, isFavorite: false)
      )
    }

    // The next midnight is a whole day later.
    await clock.advance(by: .seconds(86_399))
    await clock.advance(by: .seconds(1))
    await store.receive(\.dayEnded)
    await store.receive(\.loaded) {
      $0.page?.day = self.day("2026-12-13")
      $0.page?.entry = TodayFeature.Entry(quote: first, isFavorite: false)
    }
    await task.cancel()

    // No quote repeats until every quote was used.
    #expect(first != second)
  }

  @Test
  func aLateWakeKeepsTheNextMidnight() async throws {
    let store = makeStore()
    let task = await store.send(.view(.task))
    let first = try quote(of: "2026-12-11")
    let second = try quote(of: "2026-12-12")
    await store.receive(\.loaded) {
      $0.page = TodayFeature.Page(
        day: self.day("2026-12-11"),
        isToday: true,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(quote: first, isFavorite: false)
      )
    }

    // The device slept through midnight and woke at 09:00, so the wait for
    // midnight ends nine hours late.
    lateness.setValue(.seconds(9 * 3_600))
    await clock.advance(by: .seconds(3_600))
    await store.receive(\.dayEnded)
    await store.receive(\.loaded) {
      $0.page?.day = self.day("2026-12-12")
      $0.page?.entry = TodayFeature.Entry(quote: second, isFavorite: false)
    }

    // The next midnight is 15 hours after 09:00, not a whole day.
    await clock.advance(by: .seconds(15 * 3_600 - 1))
    await clock.advance(by: .seconds(1))
    await store.receive(\.dayEnded)
    await store.receive(\.loaded) {
      $0.page?.day = self.day("2026-12-13")
      $0.page?.entry = TodayFeature.Entry(quote: first, isFavorite: false)
    }
    await task.cancel()
  }

  @Test
  func aTimeZoneChangeShowsTheDayThere() async throws {
    let store = makeStore()
    let task = await store.send(.view(.task))
    let first = try quote(of: "2026-12-11")
    await store.receive(\.loaded) {
      $0.page = TodayFeature.Page(
        day: self.day("2026-12-11"),
        isToday: true,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(quote: first, isFavorite: false)
      )
    }

    // In London it is already 04:00 on 12 December.
    store.dependencies.timeZone = TimeZone(identifier: "Europe/London")!
    timeZoneChanges.continuation.yield()
    await store.receive(\.timeZoneChanged)
    let second = try quote(of: "2026-12-12")
    await store.receive(\.loaded) {
      $0.page = TodayFeature.Page(
        day: self.day("2026-12-12"),
        isToday: true,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(quote: second, isFavorite: false)
      )
    }
    await task.cancel()
  }

  @Test
  func aTimeZoneChangeMovesTheNextMidnight() async throws {
    let london = TimeZone(identifier: "Europe/London")!
    let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    let store = makeStore()
    // 04:00 on 12 December in London, 20 hours before its midnight.
    store.dependencies.timeZone = london
    let task = await store.send(.view(.task))
    let first = try quote(of: "2026-12-12", firstDayIn: london)
    let second = try quote(of: "2026-12-13", firstDayIn: london)
    await store.receive(\.loaded) {
      $0.page = TodayFeature.Page(
        day: self.day("2026-12-12"),
        isToday: true,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(quote: first, isFavorite: false)
      )
    }

    // In Tokyo it is 13:00 on the same day, 11 hours before its midnight.
    store.dependencies.timeZone = tokyo
    timeZoneChanges.continuation.yield()
    await store.receive(\.timeZoneChanged)
    await store.receive(\.loaded)

    await clock.advance(by: .seconds(11 * 3_600 - 1))
    await clock.advance(by: .seconds(1))
    await store.receive(\.dayEnded)
    await store.receive(\.loaded) {
      $0.page?.day = self.day("2026-12-13")
      $0.page?.entry = TodayFeature.Entry(quote: second, isFavorite: false)
    }

    // London's midnight passes, and the wait for it is gone.
    await clock.advance(by: .seconds(9 * 3_600))
    await task.cancel()
  }

  @Test
  func aFavoriteThatIsNotSavedGoesBack() async throws {
    // A database with no tables, so every write fails.
    let store = makeStore(
      TodayFeature.State(
        page: TodayFeature.Page(
          day: day("2026-12-11"),
          isToday: true,
          isMorningQuoteOn: true,
          entry: TodayFeature.Entry(quote: persuasion, isFavorite: false)
        )
      ),
      database: try DatabaseQueue()
    )

    await store.send(.view(.favoriteButtonTapped)) {
      $0.page?.entry?.isFavorite = true
    }
    await store.receive(\.favoriteNotSaved) {
      $0.page?.entry?.isFavorite = false
    }
  }

  @Test
  func theForegroundShowsTheNewDay() async throws {
    let store = makeStore(
      TodayFeature.State(
        page: TodayFeature.Page(day: day("2026-12-10"), isToday: true, isMorningQuoteOn: false, entry: nil)
      )
    )

    await store.send(.view(.scenePhaseChanged(.background)))
    await store.send(.view(.scenePhaseChanged(.active)))
    let quote = try quote(of: "2026-12-11")
    await store.receive(\.loaded) {
      $0.page = TodayFeature.Page(
        day: self.day("2026-12-11"),
        isToday: true,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(quote: quote, isFavorite: false)
      )
    }
  }

  @Test
  func aLinkedPastDayShowsItsDate() async throws {
    let past = Delivery(
      id: UUID(9),
      date: "2026-12-09",
      quoteID: copperfield.id,
      scheduledAt: try .utc("2026-12-09T13:00:00.000")
    )
    try await database.write { db in try Delivery.insert { past }.execute(db) }
    let store = makeStore(TodayFeature.State(linkedDay: .day(day("2026-12-09"))))

    await store.send(.linkedDayChanged)
    await store.receive(\.loaded) {
      $0.page = TodayFeature.Page(
        day: self.day("2026-12-09"),
        isToday: false,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(quote: self.copperfield, isFavorite: false)
      )
    }

    #expect(store.state.page?.pastDate == (try .utc("2026-12-09T00:00:00.000")))
    // A past day gets no row of its own, and today gets none until Today shows it.
    #expect(try rows() == [past])
  }

  /// A favorite of Copperfield on 1 December, from another device: no day
  /// of this device has the quote.
  func copperfieldFavorite() throws -> Favorite {
    Favorite(
      id: UUID(5),
      quoteID: copperfield.id,
      date: "2026-12-01",
      createdAt: try .utc("2026-12-01T13:05:00.000"),
      updatedAt: try .utc("2026-12-01T13:05:00.000")
    )
  }

  /// What Today shows for `copperfieldFavorite()`.
  func copperfieldFavoritePage(isFavorite: Bool = true) -> TodayFeature.Page {
    TodayFeature.Page(
      day: day("2026-12-01"),
      isToday: false,
      isMorningQuoteOn: false,
      entry: TodayFeature.Entry(quote: copperfield, isFavorite: isFavorite)
    )
  }

  @Test
  func aFavoriteShowsItsQuoteAndDate() async throws {
    let favorite = try copperfieldFavorite()
    try await database.write { db in try Favorite.insert { favorite }.execute(db) }
    let store = makeStore(
      TodayFeature.State(linkedDay: .favorite(quoteID: copperfield.id, date: day("2026-12-01")))
    )

    await store.send(.linkedDayChanged)
    await store.receive(\.loaded) {
      $0.page = self.copperfieldFavoritePage()
    }

    #expect(store.state.page?.pastDate == (try .utc("2026-12-01T00:00:00.000")))
  }

  @Test
  func aFavoriteDatedTodayStillShowsItsDate() async throws {
    let store = makeStore(
      TodayFeature.State(linkedDay: .favorite(quoteID: copperfield.id, date: day("2026-12-11")))
    )

    await store.send(.linkedDayChanged)
    await store.receive(\.loaded) {
      $0.page = TodayFeature.Page(
        day: self.day("2026-12-11"),
        isToday: false,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(quote: self.copperfield, isFavorite: false)
      )
    }

    #expect(store.state.page?.pastDate == (try .utc("2026-12-11T00:00:00.000")))
  }

  @Test
  func aFavoriteMakesNoRow() async throws {
    let favorite = try copperfieldFavorite()
    try await database.write { db in try Favorite.insert { favorite }.execute(db) }
    let store = makeStore(
      TodayFeature.State(linkedDay: .favorite(quoteID: copperfield.id, date: day("2026-12-01")))
    )

    let task = await store.send(.view(.task))
    await store.receive(\.loaded) {
      $0.page = self.copperfieldFavoritePage()
    }
    await task.cancel()

    // Neither the favorite's date nor today gets a row.
    #expect(try rows().isEmpty)
    #expect(try favorites() == [favorite])
  }

  @Test
  func theHeartOfAFavoriteRemovesAndAddsIt() async throws {
    let favorite = try copperfieldFavorite()
    try await database.write { db in try Favorite.insert { favorite }.execute(db) }
    let store = makeStore(
      TodayFeature.State(
        linkedDay: .favorite(quoteID: copperfield.id, date: day("2026-12-01")),
        page: copperfieldFavoritePage()
      )
    )

    await store.send(.view(.favoriteButtonTapped)) {
      $0.page?.entry?.isFavorite = false
    }
    await store.finish()
    var removed = favorite
    removed.updatedAt = lateEvening
    removed.deletedAt = lateEvening
    #expect(try favorites() == [removed])

    // The same row comes back, with the favorite's date.
    await store.send(.view(.favoriteButtonTapped)) {
      $0.page?.entry?.isFavorite = true
    }
    await store.finish()
    var restored = favorite
    restored.updatedAt = lateEvening
    #expect(try favorites() == [restored])
    #expect(try rows().isEmpty)
  }

  @Test
  func midnightLeavesAFavoriteAlone() async throws {
    let favorite = try copperfieldFavorite()
    try await database.write { db in try Favorite.insert { favorite }.execute(db) }
    let store = makeStore(
      TodayFeature.State(linkedDay: .favorite(quoteID: copperfield.id, date: day("2026-12-01")))
    )
    let task = await store.send(.view(.task))
    await store.receive(\.loaded) {
      $0.page = self.copperfieldFavoritePage()
    }

    // Midnight in New York is one hour later. A new time zone and the
    // foreground leave the favorite too.
    await clock.advance(by: .seconds(3_600))
    await store.receive(\.dayEnded)
    timeZoneChanges.continuation.yield()
    await store.receive(\.timeZoneChanged)
    await store.send(.view(.scenePhaseChanged(.active)))

    // The wait for midnight goes on, so the next midnight comes too.
    await clock.advance(by: .seconds(86_400))
    await store.receive(\.dayEnded)
    await task.cancel()

    #expect(try rows().isEmpty)
  }

  @Test
  func todayHasNoDateInTheTitle() {
    let page = TodayFeature.Page(day: day("2026-12-11"), isToday: true, isMorningQuoteOn: true, entry: nil)

    #expect(page.pastDate == nil)
  }

  @Test
  func theSettingsLinkAsksForSettings() async {
    let store = makeStore()

    await store.send(.view(.settingsLinkTapped))
    await store.receive(\.delegate.settingsLinkTapped)
  }

  @Test
  func aDayWithNoQuoteSaysSo() async throws {
    let store = makeStore()
    store.dependencies.quoteProvider.quotes = { [] }

    await store.send(.linkedDayChanged)
    await store.receive(\.loaded) {
      $0.page = TodayFeature.Page(
        day: self.day("2026-12-11"),
        isToday: true,
        isMorningQuoteOn: false,
        entry: nil
      )
    }

    #expect(try rows().isEmpty)
  }
}
