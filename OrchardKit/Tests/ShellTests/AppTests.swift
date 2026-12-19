import AppletKit
import ComposableArchitecture
@_spi(AppletHost) import Platform
import Testing

@testable import Shell

@MainActor
@Suite struct AppTests {
  let host = AppletHost.testApplets()

  func makeStore(_ state: AppFeature.State = AppFeature.State()) -> TestStoreOf<AppFeature> {
    TestStore(initialState: state) {
      AppFeature()
    } withDependencies: {
      $0.appletHost = host
      $0.currentPlatform = .iPhone
      $0.scopeToShell()
    }
  }

  @Test func startsWithNoApplets() async {
    let store = makeStore()
    #expect(store.state.launcher.applets.isEmpty)
    #expect(store.state.openApplet == nil)
  }

  @Test func openingShowsTheApplet() async {
    let store = makeStore()

    await store.send(\.launcher.view.tileTapped, "garden") {
      $0.launcher.order.recent = ["garden"]
    }
    await store.receive(\.launcher.delegate.open, "garden") {
      $0.presentationChanges = 1
    }
    await store.receive(\.appletOpened) {
      $0.openApplet = OpenApplet(id: "garden")
    }

    #expect(host.view(for: "garden") != nil)
  }

  @Test func openingAnotherAppletClosesTheFirst() async throws {
    try host.open("garden")
    var state = AppFeature.State()
    state.launcher.order.recent = ["garden"]
    state.openApplet = OpenApplet(id: "garden")
    let store = makeStore(state)

    await store.send(\.launcher.view.tileTapped, "weather") {
      $0.launcher.order.recent = ["weather", "garden"]
    }
    await store.receive(\.launcher.delegate.open, "weather") {
      $0.presentationChanges = 1
    }
    await store.receive(\.appletOpened) {
      $0.openApplet = OpenApplet(id: "weather")
    }

    #expect(host.view(for: "garden") == nil)
    #expect(host.view(for: "weather") != nil)
  }

  @Test func closingReturnsToTheLauncher() async throws {
    try host.open("garden")
    let store = makeStore(AppFeature.State(openApplet: OpenApplet(id: "garden")))

    await store.send(\.view.closeButtonTapped) {
      $0.openApplet = nil
      $0.presentationChanges = 1
    }
    await store.finish()

    #expect(host.view(for: "garden") == nil)
  }

  @Test func dismissingThePresentationClosesTheApplet() async throws {
    try host.open("garden")
    let store = makeStore(AppFeature.State(openApplet: OpenApplet(id: "garden")))

    await store.send(\.view.openAppletChanged, nil) {
      $0.openApplet = nil
      $0.presentationChanges = 1
    }
    await store.finish()

    #expect(host.view(for: "garden") == nil)
  }

  @Test func anUnknownAppletDoesNotOpen() async {
    let store = makeStore()

    await store.send(\.launcher.delegate.open, "retired") {
      $0.presentationChanges = 1
    }
    await store.receive(\.appletOpenFailed, 1) {
      $0.presentationChanges = 2
    }
    await store.finish()

    #expect(store.state.openApplet == nil)
  }

  @Test func aFailedOpenKeepsTheOpenApplet() async throws {
    try host.open("garden")
    let store = makeStore(AppFeature.State(openApplet: OpenApplet(id: "garden")))

    await store.send(\.launcher.delegate.open, "retired") {
      $0.presentationChanges = 1
    }
    await store.receive(\.appletOpenFailed, 1) {
      $0.presentationChanges = 2
    }
    await store.finish()

    #expect(host.view(for: "garden") != nil)
  }

  @Test func twoQuickOpensLeaveOneAppletOpen() async {
    let store = makeStore()
    // The first open runs either before the second or not at all, so the
    // actions that come back differ. The outcome does not.
    store.exhaustivity = .off

    await store.send(\.launcher.delegate.open, "garden")
    await store.send(\.launcher.delegate.open, "weather")
    await store.finish()
    await store.skipReceivedActions(strict: false)

    #expect(store.state.openApplet == OpenApplet(id: "weather"))
    #expect(host.view(for: "garden") == nil)
    #expect(host.view(for: "weather") != nil)
  }

  @Test func aFailedOpenDoesNotCloseALaterOne() async {
    let store = makeStore()
    // The failed open runs either before the second or not at all.
    store.exhaustivity = .off

    await store.send(\.launcher.delegate.open, "retired")
    await store.send(\.launcher.delegate.open, "garden")
    await store.finish()
    await store.skipReceivedActions(strict: false)

    #expect(store.state.openApplet == OpenApplet(id: "garden"))
    #expect(host.view(for: "garden") != nil)
  }

  @Test func anOpenThatEndsAfterACloseStaysClosed() async throws {
    try host.open("weather")
    let store = makeStore(AppFeature.State(openApplet: OpenApplet(id: "weather")))
    // The open runs either before the close or not at all.
    store.exhaustivity = .off

    await store.send(\.launcher.delegate.open, "garden")
    await store.send(\.view.closeButtonTapped)
    await store.finish()
    await store.skipReceivedActions(strict: false)

    #expect(store.state.openApplet == nil)
    #expect(host.view(for: "garden") == nil)
    #expect(host.view(for: "weather") == nil)
  }

  @Test func reopeningAtOnceAfterClosingKeepsTheApplet() async throws {
    try host.open("garden")
    let store = makeStore(AppFeature.State(openApplet: OpenApplet(id: "garden")))

    await store.send(\.view.closeButtonTapped) {
      $0.openApplet = nil
      $0.presentationChanges = 1
    }
    await store.send(\.launcher.delegate.open, "garden") {
      $0.presentationChanges = 2
    }
    await store.receive(\.appletOpened) {
      $0.openApplet = OpenApplet(id: "garden")
    }
    await store.finish()

    #expect(host.view(for: "garden") != nil)
  }

  @Test func aFailedOpenAfterClosingLeavesNothingOpen() async throws {
    try host.open("garden")
    let store = makeStore(AppFeature.State(openApplet: OpenApplet(id: "garden")))

    await store.send(\.view.closeButtonTapped) {
      $0.openApplet = nil
      $0.presentationChanges = 1
    }
    await store.send(\.launcher.delegate.open, "retired") {
      $0.presentationChanges = 2
    }
    await store.receive(\.appletOpenFailed, 2) {
      $0.presentationChanges = 3
    }
    await store.finish()

    #expect(host.view(for: "garden") == nil)
  }
}
