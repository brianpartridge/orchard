import ComposableArchitecture
import SQLiteData
import Testing
import URLRouting

@testable import CounterApplet

@MainActor
@Suite
struct CounterRootTests {
  let database: DatabaseQueue

  init() throws {
    database = try migratedDatabase()
  }

  @Test
  func opensEmpty() async throws {
    let store = withDependencies {
      $0.defaultDatabase = database
    } operation: {
      TestStore(initialState: RootFeature.State(databaseStatus: .open)) {
        RootFeature()
      }
    }

    await store.send(.open(.root))
    try await store.state.$counterCount.load()
    #expect(store.state.counterCount == 0)
  }

  @Test(arguments: [CounterDatabaseStatus.open, .unavailable])
  func theScreenKnowsWhetherTheDataOpened(status: CounterDatabaseStatus) {
    let state = withDependencies {
      $0.counterDatabaseStatus = status
      $0.defaultDatabase = database
    } operation: {
      CounterApplet.initialState()
    }

    #expect(state.databaseStatus == status)
  }

  @Test
  func theSessionOpensTheRootLink() {
    let session = withDependencies {
      $0.defaultDatabase = database
    } operation: {
      CounterApplet.makeSession()
    }

    #expect(session.open(URLRequestData()))
  }

  @Test
  func theSessionDoesNotRecogniseAnUnknownLink() {
    let session = withDependencies {
      $0.defaultDatabase = database
    } operation: {
      CounterApplet.makeSession()
    }

    #expect(!session.open(URLRequestData(path: "nope")))
  }
}
