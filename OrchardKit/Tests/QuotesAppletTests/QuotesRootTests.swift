import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import Testing
import URLRouting

@testable import QuotesApplet

@MainActor
@Suite
struct QuotesRootTests {
  @Test
  func opensOnToday() async {
    let store = TestStore(initialState: RootFeature.State(databaseStatus: .open)) {
      RootFeature()
    }

    #expect(store.state.destination == nil)
    await store.send(.open(.root))
  }

  @Test
  func theRootLinkShowsToday() async {
    let store = TestStore(initialState: RootFeature.State(databaseStatus: .open, destination: .settings)) {
      RootFeature()
    }

    await store.send(.open(.root)) {
      $0.destination = nil
    }
  }

  @Test
  func theHistoryButtonOpensHistory() async {
    let store = TestStore(initialState: RootFeature.State(databaseStatus: .open)) {
      RootFeature()
    }

    await store.send(.view(.historyButtonTapped)) {
      $0.destination = .history
    }
    await store.send(.view(.destinationChanged(nil))) {
      $0.destination = nil
    }
  }

  @Test
  func theSettingsButtonOpensSettings() async {
    let store = TestStore(initialState: RootFeature.State(databaseStatus: .open)) {
      RootFeature()
    }

    await store.send(.view(.settingsButtonTapped)) {
      $0.destination = .settings
    }
  }

  @Test
  func theLinkOnTodayOpensSettings() async {
    let store = TestStore(initialState: RootFeature.State(databaseStatus: .open)) {
      RootFeature()
    }

    await store.send(.today(.view(.settingsLinkTapped)))
    await store.receive(\.today.delegate.settingsLinkTapped) {
      $0.destination = .settings
    }
  }

  @Test
  func aFavoriteTapClosesHistory() async throws {
    let quote = Quote(
      id: "quote-1",
      text: "Quote 1",
      author: "Author 1",
      work: "Work 1",
      year: 1900,
      source: ""
    )
    let date = try #require(QuoteDay("2026-12-01"))
    let database = try migratedDatabase()
    let now = try Date.utc("2026-12-12T04:00:00.000")
    let pastDay = try #require(QuoteDay("2026-12-09"))
    let store = TestStore(
      initialState: RootFeature.State(
        databaseStatus: .open,
        destination: .history,
        today: TodayFeature.State(linkedDay: .day(pastDay))
      )
    ) {
      RootFeature()
    } withDependencies: {
      $0.defaultDatabase = database
      $0.keyValueStore = quotesKeyValueStore()
      $0.date.now = now
      $0.calendar = Calendar(identifier: .gregorian)
      $0.timeZone = .gmt
      $0.quoteProvider.quotes = { [quote] }
    }

    // The favorite replaces the past day on Today.
    await store.send(.history(.delegate(.favoriteTapped(quoteID: "quote-1", date: date)))) {
      $0.destination = nil
      $0.today.linkedDay = .favorite(quoteID: "quote-1", date: date)
    }
    await store.receive(\.today.linkedDayChanged)
    await store.receive(\.today.loaded) {
      $0.today.page = TodayFeature.Page(
        day: date,
        isToday: false,
        isMorningQuoteOn: false,
        entry: TodayFeature.Entry(quote: quote, isFavorite: false)
      )
    }
  }

  @Test(arguments: [QuotesDatabaseStatus.open, .unavailable])
  func theScreenKnowsWhetherTheDataOpened(status: QuotesDatabaseStatus) {
    let state = withDependencies {
      $0.quotesDatabaseStatus = status
    } operation: {
      QuotesApplet.initialState()
    }

    // Not the whole state: each root has its own order of sync reports, so
    // two new states are never equal.
    #expect(state.databaseStatus == status)
    #expect(state.destination == nil)
  }

  @Test
  func theSessionOpensTheRootLink() {
    let session = QuotesApplet.makeSession()

    #expect(session.open(URLRequestData()))
  }

  @Test(arguments: ["history", "settings"])
  func theSessionOpensAScreenLink(path: String) {
    let session = QuotesApplet.makeSession()

    #expect(session.open(URLRequestData(path: path)))
  }

  @Test
  func theSessionDoesNotRecognizeAnUnknownLink() {
    let session = QuotesApplet.makeSession()

    #expect(!session.open(URLRequestData(path: "nope")))
  }
}
