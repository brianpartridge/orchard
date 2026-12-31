import ComposableArchitecture
import Testing
import URLRouting

@testable import HomeKitBrowserApplet

@MainActor
@Suite
struct HomeKitBrowserRootTests {
  @Test
  func opensOnLoading() {
    let store = TestStore(initialState: HomeKitBrowserApplet.initialState()) {
      RootFeature()
    }

    #expect(store.state.content == .loading)
  }

  @Test
  func theRootLinkChangesNothing() async {
    let store = TestStore(initialState: RootFeature.State()) {
      RootFeature()
    }

    await store.send(.open(.root))
  }

  @Test
  func theSessionOpensTheRootLink() {
    let session = HomeKitBrowserApplet.makeSession()

    #expect(session.open(URLRequestData()))
  }

  @Test
  func theSessionDoesNotRecognizeAnotherLink() {
    let session = HomeKitBrowserApplet.makeSession()

    #expect(!session.open(URLRequestData(path: "home")))
  }
}
