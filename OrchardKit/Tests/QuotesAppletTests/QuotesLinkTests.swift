import AppletKit
import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import Testing

@testable import QuotesApplet

@MainActor
@Suite
struct QuotesLinkTests {
  /// 20:00 on 11 December in UTC, which is already 12 December in Auckland.
  let now: Date
  let auckland = TimeZone(identifier: "Pacific/Auckland")!
  let database: DatabaseQueue
  let suite = quotesKeyValueStore()
  let reports = LockIsolated(0)

  init() throws {
    now = try .utc("2026-12-11T20:00:00.000")
    database = try migratedDatabase()
  }

  func day(_ text: String) -> QuoteDay {
    QuoteDay(text)!
  }

  /// The quote of `delivery(id, date)`. The quote provider calls it off the main actor.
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

  func delivery(_ id: Int, _ date: String, openedAt: Date? = nil) throws -> Delivery {
    Delivery(
      id: UUID(id),
      date: date,
      quoteID: "quote-\(id)",
      scheduledAt: try .utc("\(date)T08:00:00.000"),
      openedAt: openedAt
    )
  }

  /// What Today shows for the row `delivery(id, date)`.
  func page(_ id: Int, _ date: String, isToday: Bool) -> TodayFeature.Page {
    TodayFeature.Page(
      day: day(date),
      isToday: isToday,
      isMorningQuoteOn: false,
      entry: TodayFeature.Entry(quote: quote(id), isFavorite: false)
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

  func makeStore(
    _ state: RootFeature.State = RootFeature.State(databaseStatus: .open),
    now: Date? = nil
  ) -> TestStoreOf<RootFeature> {
    TestStore(initialState: state) {
      RootFeature()
    } withDependencies: { [database, suite, reports, auckland] in
      $0.defaultDatabase = database
      $0.keyValueStore = suite
      $0.date.now = now ?? self.now
      $0.calendar = Calendar(identifier: .gregorian)
      $0.timeZone = auckland
      $0.quoteProvider.quotes = { [quote(1), quote(2)] }
      $0.appletContext.reportUnrecognizedLink = { reports.withValue { $0 += 1 } }
    }
  }

  @Test
  func aDayLinkSelectsTheDay() async throws {
    try seed(try delivery(1, "2026-12-10"), try delivery(2, "2026-12-11"))
    let store = makeStore(RootFeature.State(databaseStatus: .open, destination: .history))

    await store.send(.open(.day(day("2026-12-10")))) {
      $0.destination = nil
    }
    await store.receive(\.dayOpened) {
      $0.today.linkedDay = .day(self.day("2026-12-10"))
    }
    await store.receive(\.today.linkedDayChanged)
    await store.receive(\.today.loaded) {
      $0.today.page = self.page(1, "2026-12-10", isToday: false)
    }

    #expect(reports.value == 0)
  }

  @Test
  func todayInTheUsersTimeZoneIsADeliveredDay() async throws {
    try seed(try delivery(1, "2026-12-12"))
    let store = makeStore()

    await store.send(.open(.day(day("2026-12-12"))))
    // A link to today follows today, so Today moves on at midnight. Today
    // already shows today, so nothing changes on screen.
    await store.receive(\.dayOpened)

    #expect(try all() == [try delivery(1, "2026-12-12", openedAt: now)])
    #expect(reports.value == 0)
  }

  @Test
  func aFutureDayShowsTheBanner() async throws {
    // The window already has the row of a future day, and the link must not reveal it.
    try seed(try delivery(1, "2026-12-12"), try delivery(2, "2026-12-13"))
    let store = makeStore(RootFeature.State(databaseStatus: .open, destination: .settings))

    await store.send(.open(.day(day("2026-12-13")))) {
      $0.destination = nil
    }
    await store.finish()

    #expect(try all() == [try delivery(1, "2026-12-12"), try delivery(2, "2026-12-13")])
    #expect(reports.value == 1)
  }

  @Test
  func aPastDayWithNoQuoteShowsTheBanner() async throws {
    try seed(try delivery(1, "2026-12-11"))
    let store = makeStore()

    await store.send(.open(.day(day("2026-12-01"))))
    await store.finish()

    #expect(try all() == [try delivery(1, "2026-12-11")])
    #expect(reports.value == 1)
  }

  @Test
  func aDayWithNoQuoteGoesBackToToday() async throws {
    try seed(try delivery(1, "2026-12-12"))
    let store = makeStore(
      RootFeature.State(databaseStatus: .open, today: TodayFeature.State(linkedDay: .day(day("2026-12-10"))))
    )

    await store.send(.open(.day(day("2026-12-01")))) {
      $0.today.linkedDay = nil
    }
    await store.receive(\.today.linkedDayChanged)
    await store.receive(\.today.loaded) {
      $0.today.page = self.page(1, "2026-12-12", isToday: true)
    }
    await store.finish()

    #expect(reports.value == 1)
  }

  @Test
  func aDayLinkSetsOpenedAtOnce() async throws {
    try seed(try delivery(1, "2026-12-10"), try delivery(2, "2026-12-11"))
    let store = makeStore()

    await store.send(.open(.day(day("2026-12-10"))))
    await store.receive(\.dayOpened) {
      $0.today.linkedDay = .day(self.day("2026-12-10"))
    }
    await store.receive(\.today.linkedDayChanged)
    await store.receive(\.today.loaded) {
      $0.today.page = self.page(1, "2026-12-10", isToday: false)
    }
    #expect(try all() == [try delivery(1, "2026-12-10", openedAt: now), try delivery(2, "2026-12-11")])

    let later = makeStore(now: now.addingTimeInterval(3_600))
    await later.send(.open(.day(day("2026-12-10"))))
    await later.receive(\.dayOpened) {
      $0.today.linkedDay = .day(self.day("2026-12-10"))
    }
    await later.receive(\.today.linkedDayChanged)
    await later.receive(\.today.loaded) {
      $0.today.page = self.page(1, "2026-12-10", isToday: false)
    }

    #expect(try all() == [try delivery(1, "2026-12-10", openedAt: now), try delivery(2, "2026-12-11")])
    #expect(reports.value == 0)
  }

  @Test
  func aLaterLinkWinsOverAnOpeningDay() async throws {
    try seed(try delivery(1, "2026-12-10"), try delivery(2, "2026-12-12"))
    let store = makeStore()
    // The database writes on its own queue, so the day may arrive before the
    // root link or be canceled by it. Either way Today must end on today.
    // Only a day that arrives after the root link would change that, so the
    // test catches a missing cancel only when the write ends after the link.
    store.exhaustivity = .off

    await store.send(.open(.day(day("2026-12-10"))))
    await store.send(.open(.root))
    await store.finish()

    #expect(store.state.destination == nil)
    #expect(store.state.today.linkedDay == nil)
    #expect(reports.value == 0)
  }

  @Test
  func historyAndSettingsOpenTheirScreen() async throws {
    try seed(try delivery(1, "2026-12-11"))
    let store = makeStore()

    await store.send(.open(.history)) {
      $0.destination = .history
    }
    await store.send(.open(.settings)) {
      $0.destination = .settings
    }

    #expect(try all() == [try delivery(1, "2026-12-11")])
    #expect(reports.value == 0)
  }

  @Test
  func theRootLinkGoesBackToToday() async throws {
    try seed(try delivery(1, "2026-12-12"))
    let store = makeStore(
      RootFeature.State(
        databaseStatus: .open,
        destination: .history,
        today: TodayFeature.State(linkedDay: .day(day("2026-12-10")))
      )
    )

    await store.send(.open(.root)) {
      $0.destination = nil
      $0.today.linkedDay = nil
    }
    await store.receive(\.today.linkedDayChanged)
    await store.receive(\.today.loaded) {
      $0.today.page = self.page(1, "2026-12-12", isToday: true)
    }
  }

  @Test
  func theRootLinkReplacesAFavorite() async throws {
    try seed(try delivery(1, "2026-12-12"))
    let store = makeStore(
      RootFeature.State(
        databaseStatus: .open,
        today: TodayFeature.State(linkedDay: .favorite(quoteID: "quote-2", date: day("2026-12-01")))
      )
    )

    await store.send(.open(.root)) {
      $0.today.linkedDay = nil
    }
    await store.receive(\.today.linkedDayChanged)
    await store.receive(\.today.loaded) {
      $0.today.page = self.page(1, "2026-12-12", isToday: true)
    }
  }

  @Test
  func aDayLinkChangesNothingWhenTheDataIsUnavailable() async throws {
    try seed(try delivery(1, "2026-12-10"))
    let store = makeStore(RootFeature.State(databaseStatus: .unavailable, destination: .history))

    await store.send(.open(.day(day("2026-12-10")))) {
      $0.destination = nil
    }
    await store.finish()

    #expect(try all() == [try delivery(1, "2026-12-10")])
    #expect(reports.value == 0)
  }
}
