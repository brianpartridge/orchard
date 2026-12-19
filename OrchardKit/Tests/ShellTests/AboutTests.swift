import ComposableArchitecture
import Testing

@testable import Shell

@MainActor
@Suite struct AboutTests {
  @Test func formatsTheBuildAndTheSHA() {
    let info = AppInfo(
      version: "0.1",
      build: "42",
      gitSHA: "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678"
    )

    #expect(info.shortSHA == "a1b2c3d")
    #expect(info.summary == "Orchard 0.1 (42), commit a1b2c3d")
  }

  @Test func aLocalBuildKeepsItsName() {
    let info = AppInfo(version: "0.1", build: "1", gitSHA: "local")

    #expect(info.shortSHA == "local")
    #expect(info.summary == "Orchard 0.1 (1), commit local")
  }

  @Test func showsTheValuesOfTheApp() async {
    let info = AppInfo(version: "0.1", build: "42", gitSHA: "a1b2c3d4e5f6")
    let store = TestStore(initialState: AboutFeature.State()) {
      AboutFeature()
    } withDependencies: {
      $0.appInfo = info
    }

    await store.send(.view(.task)) {
      $0.info = info
    }
  }

  @Test func copiesTheText() async {
    let info = AppInfo(version: "0.1", build: "42", gitSHA: "a1b2c3d4e5f6")
    let copied = LockIsolated<[String]>([])
    let store = TestStore(initialState: AboutFeature.State(info: info)) {
      AboutFeature()
    } withDependencies: {
      $0.pasteboard.copy = { text in copied.withValue { $0.append(text) } }
    }

    await store.send(.view(.copyTapped)) {
      $0.didCopy = true
    }
    await store.finish()

    #expect(copied.value == ["Orchard 0.1 (42), commit a1b2c3d"])
  }

  @Test func copiesNothingBeforeTheValuesShow() async {
    let store = TestStore(initialState: AboutFeature.State()) {
      AboutFeature()
    }

    await store.send(.view(.copyTapped))
  }
}
