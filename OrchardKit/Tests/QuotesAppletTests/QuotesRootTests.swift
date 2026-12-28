import ComposableArchitecture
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

  @Test(arguments: [QuotesDatabaseStatus.open, .unavailable])
  func theScreenKnowsWhetherTheDataOpened(status: QuotesDatabaseStatus) {
    let state = withDependencies {
      $0.quotesDatabaseStatus = status
    } operation: {
      QuotesApplet.initialState()
    }

    #expect(state == RootFeature.State(databaseStatus: status))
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
