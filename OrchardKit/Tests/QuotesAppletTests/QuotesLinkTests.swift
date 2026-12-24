import AppletKit
import ComposableArchitecture
import Foundation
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
  let reports = LockIsolated(0)

  init() throws {
    now = try .utc("2026-12-11T20:00:00.000")
    database = try migratedDatabase()
  }

  func day(_ text: String) -> QuoteDay {
    QuoteDay(text)!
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
    } withDependencies: { [database, reports, auckland] in
      $0.defaultDatabase = database
      $0.date.now = now ?? self.now
      $0.timeZone = auckland
      $0.appletContext.reportUnrecognizedLink = { reports.withValue { $0 += 1 } }
    }
  }

  @Test
  func aDayLinkSelectsTheDay() async throws {
    try seed(try delivery(1, "2026-12-10"), try delivery(2, "2026-12-11"))
    let store = makeStore(RootFeature.State(databaseStatus: .open, tab: .history))

    await store.send(.open(.day(day("2026-12-10")))) {
      $0.tab = .today
    }
    await store.receive(\.dayOpened) {
      $0.day = self.day("2026-12-10")
    }

    #expect(reports.value == 0)
  }

  @Test
  func todayInTheUsersTimeZoneIsADeliveredDay() async throws {
    try seed(try delivery(1, "2026-12-12"))
    let store = makeStore()

    await store.send(.open(.day(day("2026-12-12"))))
    await store.receive(\.dayOpened) {
      $0.day = self.day("2026-12-12")
    }

    #expect(try all() == [try delivery(1, "2026-12-12", openedAt: now)])
    #expect(reports.value == 0)
  }

  @Test
  func aFutureDayShowsTheBanner() async throws {
    // The window already has the row of a future day, and the link must not reveal it.
    try seed(try delivery(1, "2026-12-12"), try delivery(2, "2026-12-13"))
    let store = makeStore(RootFeature.State(databaseStatus: .open, tab: .settings))

    await store.send(.open(.day(day("2026-12-13")))) {
      $0.tab = .today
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
    let store = makeStore(RootFeature.State(databaseStatus: .open, day: day("2026-12-10")))

    await store.send(.open(.day(day("2026-12-01")))) {
      $0.day = nil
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
      $0.day = self.day("2026-12-10")
    }
    #expect(try all() == [try delivery(1, "2026-12-10", openedAt: now), try delivery(2, "2026-12-11")])

    let later = makeStore(now: now.addingTimeInterval(3_600))
    await later.send(.open(.day(day("2026-12-10"))))
    await later.receive(\.dayOpened) {
      $0.day = self.day("2026-12-10")
    }

    #expect(try all() == [try delivery(1, "2026-12-10", openedAt: now), try delivery(2, "2026-12-11")])
    #expect(reports.value == 0)
  }

  @Test
  func aLaterLinkWinsOverAnOpeningDay() async throws {
    try seed(try delivery(1, "2026-12-10"))
    let store = makeStore()
    // The database writes on its own queue, so the day may arrive before the
    // root link or be cancelled by it. Either way Today must end on today.
    // Only a day that arrives after the root link would change that, so the
    // test catches a missing cancel only when the write ends after the link.
    store.exhaustivity = .off

    await store.send(.open(.day(day("2026-12-10"))))
    await store.send(.open(.root))
    await store.finish()

    #expect(store.state.tab == .today)
    #expect(store.state.day == nil)
    #expect(reports.value == 0)
  }

  @Test
  func historyAndSettingsSelectTheirTab() async throws {
    try seed(try delivery(1, "2026-12-11"))
    let store = makeStore()

    await store.send(.open(.history)) {
      $0.tab = .history
    }
    await store.send(.open(.settings)) {
      $0.tab = .settings
    }

    #expect(try all() == [try delivery(1, "2026-12-11")])
    #expect(reports.value == 0)
  }

  @Test
  func theRootLinkGoesBackToToday() async {
    let store = makeStore(RootFeature.State(databaseStatus: .open, tab: .history, day: day("2026-12-10")))

    await store.send(.open(.root)) {
      $0.tab = .today
      $0.day = nil
    }
  }

  @Test
  func aDayLinkChangesNothingWhenTheDataIsUnavailable() async throws {
    try seed(try delivery(1, "2026-12-10"))
    let store = makeStore(RootFeature.State(databaseStatus: .unavailable, tab: .history))

    await store.send(.open(.day(day("2026-12-10")))) {
      $0.tab = .today
    }
    await store.finish()

    #expect(try all() == [try delivery(1, "2026-12-10")])
    #expect(reports.value == 0)
  }
}
