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

    #expect(store.state.tab == .today)
    await store.send(.open(.root))
  }

  @Test
  func theRootLinkShowsToday() async {
    let store = TestStore(initialState: RootFeature.State(databaseStatus: .open, tab: .settings)) {
      RootFeature()
    }

    await store.send(.open(.root)) {
      $0.tab = .today
    }
  }

  @Test
  func selectingATabShowsIt() async {
    let store = TestStore(initialState: RootFeature.State(databaseStatus: .open)) {
      RootFeature()
    }

    await store.send(.view(.tabSelected(.history))) {
      $0.tab = .history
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
  func theSessionOpensATabLink(path: String) {
    let session = QuotesApplet.makeSession()

    #expect(session.open(URLRequestData(path: path)))
  }

  @Test
  func theSessionDoesNotRecogniseAnUnknownLink() {
    let session = QuotesApplet.makeSession()

    #expect(!session.open(URLRequestData(path: "nope")))
  }
}
