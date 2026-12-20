import ComposableArchitecture
import Testing
import URLRouting

@testable import QuotesApplet

@MainActor
@Suite
struct QuotesRootTests {
  @Test
  func opensOnToday() async {
    let store = TestStore(initialState: RootFeature.State()) {
      RootFeature()
    }

    #expect(store.state.tab == .today)
    await store.send(.open(.root))
  }

  @Test
  func theRootLinkShowsToday() async {
    let store = TestStore(initialState: RootFeature.State(tab: .settings)) {
      RootFeature()
    }

    await store.send(.open(.root)) {
      $0.tab = .today
    }
  }

  @Test
  func selectingATabShowsIt() async {
    let store = TestStore(initialState: RootFeature.State()) {
      RootFeature()
    }

    await store.send(.view(.tabSelected(.history))) {
      $0.tab = .history
    }
  }

  @Test
  func theSessionOpensTheRootLink() {
    let session = QuotesApplet.makeSession()

    #expect(session.open(URLRequestData()))
  }

  @Test
  func theSessionDoesNotRecogniseAnUnknownLink() {
    let session = QuotesApplet.makeSession()

    #expect(!session.open(URLRequestData(path: "nope")))
  }
}
