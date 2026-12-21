import ComposableArchitecture
import Testing
import URLRouting

@testable import CounterApplet

@MainActor
@Suite
struct CounterRootTests {
  @Test
  func opensEmpty() async {
    let store = TestStore(initialState: RootFeature.State(databaseStatus: .open)) {
      RootFeature()
    }

    await store.send(.open(.root))
  }

  @Test(arguments: [CounterDatabaseStatus.open, .unavailable])
  func theScreenKnowsWhetherTheDataOpened(status: CounterDatabaseStatus) {
    let state = withDependencies {
      $0.counterDatabaseStatus = status
    } operation: {
      CounterApplet.initialState()
    }

    #expect(state == RootFeature.State(databaseStatus: status))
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
