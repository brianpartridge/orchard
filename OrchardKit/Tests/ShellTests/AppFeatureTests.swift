import ComposableArchitecture
import Testing

@testable import Shell

@MainActor
@Suite struct AppFeatureTests {
  @Test func startsWithNoApplets() async {
    let store = TestStore(initialState: AppFeature.State()) {
      AppFeature()
    }
    #expect(store.state.launcher.applets.isEmpty)
    await store.finish()
  }
}
