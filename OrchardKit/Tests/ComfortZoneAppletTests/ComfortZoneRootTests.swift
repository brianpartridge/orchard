import ComposableArchitecture
import Testing
import URLRouting

@testable import ComfortZoneApplet

@MainActor
@Suite
struct ComfortZoneRootTests {
  @Test
  func opensOnLoading() {
    let store = TestStore(initialState: ComfortZoneApplet.initialState()) {
      RootFeature()
    }

    #expect(store.state.content == .loading)
  }

  @Test
  func theRootLinkChangesNothing() async {
    let store = TestStore(initialState: RootFeature.State(databaseStatus: .open)) {
      RootFeature()
    }

    await store.send(.open(.root))
  }

  @Test
  func theSessionOpensTheRootLink() {
    let session = ComfortZoneApplet.makeSession()

    #expect(session.open(URLRequestData()))
  }

  @Test
  func theSessionDoesNotRecognizeAnotherLink() {
    let session = ComfortZoneApplet.makeSession()

    #expect(!session.open(URLRequestData(path: "zone")))
  }
}
