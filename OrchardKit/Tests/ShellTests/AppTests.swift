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

  /// A store with garden open, as the store opens it.
  func storeShowingGarden() async -> TestStoreOf<AppFeature> {
    let store = makeStore()
    await store.send(\.launcher.delegate.open, "garden") {
      $0.presentationChanges = 1
    }
    await store.receive(\.presented) {
      $0.openApplet = OpenApplet(id: "garden")
    }
    return store
  }

  @Test func startsWithNoApplets() async {
    let store = makeStore()
    #expect(store.state.launcher.applets.isEmpty)
    #expect(store.state.openApplet == nil)
  }

  @Test func openingShowsTheApplet() async {
    let store = makeStore()

    await store.send(\.launcher.view.tileTapped, "garden")
    await store.receive(\.launcher.delegate.open, "garden") {
      $0.presentationChanges = 1
    }
    await store.receive(\.presented) {
      $0.openApplet = OpenApplet(id: "garden")
    }

    #expect(host.view(for: "garden") != nil)
  }

  @Test func openingAnotherAppletClosesTheFirst() async {
    let store = await storeShowingGarden()

    await store.send(\.launcher.view.tileTapped, "weather")
    await store.receive(\.launcher.delegate.open, "weather") {
      $0.presentationChanges = 2
    }
    await store.receive(\.presented) {
      $0.openApplet = OpenApplet(id: "weather")
    }

    #expect(host.view(for: "garden") == nil)
    #expect(host.view(for: "weather") != nil)
  }

  @Test func closingReturnsToTheLauncher() async {
    let store = await storeShowingGarden()

    await store.send(\.view.closeButtonTapped) {
      $0.openApplet = nil
      $0.presentationChanges = 2
    }
    await store.receive(\.presented)

    #expect(host.view(for: "garden") == nil)
  }

  @Test func dismissingThePresentationClosesTheApplet() async {
    let store = await storeShowingGarden()

    await store.send(\.view.openAppletChanged, nil) {
      $0.openApplet = nil
      $0.presentationChanges = 2
    }
    await store.receive(\.presented)

    #expect(host.view(for: "garden") == nil)
  }

  @Test func anUnknownAppletDoesNotOpen() async {
    let store = makeStore()

    await store.send(\.launcher.delegate.open, "retired") {
      $0.presentationChanges = 1
    }
    await store.receive(\.presented)

    #expect(store.state.openApplet == nil)
  }

  @Test func aFailedOpenKeepsTheOpenApplet() async {
    let store = await storeShowingGarden()

    await store.send(\.launcher.delegate.open, "retired") {
      $0.presentationChanges = 2
    }
    await store.receive(\.presented)

    #expect(store.state.openApplet == OpenApplet(id: "garden"))
    #expect(host.view(for: "garden") != nil)
  }

  @Test func aFailedOpenAfterClosingLeavesNothingOpen() async {
    let store = await storeShowingGarden()
    // The close runs before the open or not at all.
    store.exhaustivity = .off

    await store.send(\.view.closeButtonTapped)
    await store.send(\.launcher.delegate.open, "retired")
    await store.finish()
    await store.skipReceivedActions(strict: false)

    #expect(store.state.openApplet == nil)
    #expect(host.view(for: "garden") == nil)
  }

  @Test func reopeningAtOnceAfterClosingKeepsTheApplet() async {
    let store = await storeShowingGarden()
    // The close runs before the open or not at all.
    store.exhaustivity = .off

    await store.send(\.view.closeButtonTapped)
    await store.send(\.launcher.delegate.open, "garden")
    await store.finish()
    await store.skipReceivedActions(strict: false)

    #expect(store.state.openApplet == OpenApplet(id: "garden"))
    #expect(host.view(for: "garden") != nil)
  }

  // Two changes in a row: the first can run before the second's reducer,
  // between the second's reducer and its effect, or not at all. These tests
  // check the outcome. `AppletHostTests` and the two tests after them check
  // each step.

  @Test func twoQuickOpensLeaveOneAppletOpen() async {
    let store = makeStore()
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
    store.exhaustivity = .off

    await store.send(\.launcher.delegate.open, "retired")
    await store.send(\.launcher.delegate.open, "garden")
    await store.finish()
    await store.skipReceivedActions(strict: false)

    #expect(store.state.openApplet == OpenApplet(id: "garden"))
    #expect(host.view(for: "garden") != nil)
  }

  @Test func anOpenThatEndsAfterACloseStaysClosed() async {
    let store = await storeShowingGarden()
    store.exhaustivity = .off

    await store.send(\.launcher.delegate.open, "weather")
    await store.send(\.view.closeButtonTapped)
    await store.finish()
    await store.skipReceivedActions(strict: false)

    #expect(store.state.openApplet == nil)
    #expect(host.view(for: "garden") == nil)
    #expect(host.view(for: "weather") == nil)
  }

  // MARK: - Silent pushes

  /// A store of the app with `herbs`, which syncs, before launch. Its shell
  /// notifications give no tap and no badge count.
  func launchStore(
    host: AppletHost,
    account: TestCloudAccount,
    registrations: LockIsolated<Int>
  ) -> TestStoreOf<AppFeature> {
    TestStore(initialState: AppFeature.State()) {
      AppFeature()
    } withDependencies: {
      $0.appletHost = host
      $0.cloudAccount = account.client
      $0.currentPlatform = .iPhone
      $0.remoteNotifications = RemoteNotifications {
        registrations.withValue { $0 += 1 }
      }
      $0.shellNotifications.taps = { AsyncStream { $0.finish() } }
      $0.shellNotifications.setBadgeCount = { _ in }
      $0.scopeToShell()
    }
  }

  /// Launches `store` until the first badge counts show, after the
  /// registration, then stops listening.
  func launch(_ store: TestStoreOf<AppFeature>) async {
    let launching = await store.send(.launched)
    await store.receive(\.badgeCountsChanged, [:])
    await launching.cancel()
  }

  let syncingHost = AppletHost {
    [AnyApplet(GardenApplet.self), AnyApplet(HerbsApplet.self)]
  }

  @Test func launchRegistersForPushWhenAnAppletSyncs() async {
    let registrations = LockIsolated(0)
    let store = launchStore(
      host: syncingHost,
      account: TestCloudAccount(.available),
      registrations: registrations
    )

    await launch(store)

    #expect(registrations.value == 1)
  }

  @Test func launchDoesNotRegisterWithoutCloudKit() async {
    let registrations = LockIsolated(0)
    let store = launchStore(
      host: syncingHost,
      account: TestCloudAccount(.notKnown, isEnabled: false),
      registrations: registrations
    )

    await launch(store)

    #expect(registrations.value == 0)
  }

  @Test func launchDoesNotRegisterWhenNoAppletSyncs() async {
    let registrations = LockIsolated(0)
    let store = launchStore(host: host, account: TestCloudAccount(.available), registrations: registrations)

    await launch(store)

    #expect(registrations.value == 0)
  }

  @Test func launchReadsNoAccountStatus() async {
    let account = TestCloudAccount(.available)
    let log = HostLog()
    let host = withDependencies {
      $0.hostLog = log
    } operation: {
      AppletHost { [AnyApplet(HerbsApplet.self), AnyApplet(HarvestApplet.self)] }
    }
    let store = launchStore(host: host, account: account, registrations: LockIsolated(0))

    await launch(store)

    #expect(account.containersAsked.isEmpty)
    #expect(log.events.isEmpty)
  }

  @Test func aLateResultDoesNotReopenAClosedApplet() async {
    // The user closed the applet in change 2, which has not run yet.
    let store = makeStore(AppFeature.State(presentationChanges: 2))

    await store.send(.presented("garden", change: 1))
  }

  @Test func aLateResultFollowsTheHostWhileAnAppletIsOpen() async {
    // Change 2 opens another applet and has not run yet.
    let store = makeStore(AppFeature.State(openApplet: OpenApplet(id: "weather"), presentationChanges: 2))

    await store.send(.presented("garden", change: 1)) {
      $0.openApplet = OpenApplet(id: "garden")
    }
  }
}
