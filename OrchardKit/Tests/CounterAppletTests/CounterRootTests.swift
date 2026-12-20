import ComposableArchitecture
import Testing
import URLRouting

@testable import CounterApplet

@MainActor
@Suite
struct CounterRootTests {
  @Test
  func opensEmpty() async {
    let store = TestStore(initialState: RootFeature.State()) {
      RootFeature()
    }

    await store.send(.open(.root))
  }

  @Test
  func theSessionOpensTheRootLink() {
    let session = CounterApplet.makeSession()

    #expect(session.open(URLRequestData()))
  }

  @Test
  func theSessionDoesNotRecogniseAnUnknownLink() {
    let session = CounterApplet.makeSession()

    #expect(!session.open(URLRequestData(path: "nope")))
  }
}
