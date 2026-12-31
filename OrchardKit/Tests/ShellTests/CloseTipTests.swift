import AppletKit
import ComposableArchitecture
import Foundation
@_spi(AppletHost) import Platform
import Testing

@testable import Shell

@MainActor
@Suite struct CloseTipTests {
  let host = AppletHost.testApplets()
  /// The shell's own key-value store, in a temporary suite, kept for the
  /// whole test as on a device.
  let shellStore = withDependencies {
    $0.scopeToShell()
  } operation: {
    @Dependency(\.keyValueStore) var store
    return store
  }

  func makeStore(
    _ state: AppFeature.State = AppFeature.State(openApplet: OpenApplet(id: "garden")),
    platform: AppletPlatform = .iPhone
  ) -> TestStoreOf<AppFeature> {
    TestStore(initialState: state) {
      AppFeature()
    } withDependencies: {
      $0.appletHost = host
      $0.currentPlatform = platform
      $0.scopeToShell()
      $0.keyValueStore = shellStore
      // A value that does not decode moves aside under a timestamp and an id.
      $0.date.now = Date(timeIntervalSince1970: 0)
      $0.uuid = .incrementing
    }
  }

  var progress: CloseTipProgress {
    CloseTipProgress.load(from: shellStore)
  }

  /// The tip shows, then the user taps "Got it".
  func showAndDismiss(_ store: TestStoreOf<AppFeature>) async {
    await store.send(\.closeTip.view.appletAppeared) {
      $0.closeTip.isShowing = true
    }
    await store.send(\.closeTip.view.gotItTapped) {
      $0.closeTip.isShowing = false
    }
  }

  @Test func theTipShowsForTheFirstThreeOpens() async {
    let store = makeStore()

    await showAndDismiss(store)
    await showAndDismiss(store)
    await showAndDismiss(store)
    await store.send(\.closeTip.view.appletAppeared)

    #expect(progress == CloseTipProgress(opens: 3, hasClosedWithSwipe: false))
  }

  @Test func theCountIsSharedByAllApplets() async {
    let store = makeStore()

    await showAndDismiss(store)
    await showAndDismiss(store)
    await store.send(\.launcher.delegate.open, "weather") {
      $0.presentationChanges = 1
    }
    await store.receive(\.presented) {
      $0.openApplet = OpenApplet(id: "weather")
    }
    await showAndDismiss(store)
    await store.send(\.launcher.delegate.open, "timer") {
      $0.presentationChanges = 2
    }
    await store.receive(\.presented) {
      $0.openApplet = OpenApplet(id: "timer")
    }
    await store.send(\.closeTip.view.appletAppeared)

    #expect(progress.opens == 3)
  }

  @Test func closingWithTheSwipeStopsTheTip() async {
    let store = makeStore()

    await store.send(\.closeTip.view.appletAppeared) {
      $0.closeTip.isShowing = true
    }
    await store.send(\.view.closeSwipeEnded, CloseSwipe(distance: 300, screenHeight: 800)) {
      $0.closeTip.isShowing = false
      $0.openApplet = nil
      $0.presentationChanges = 1
    }
    await store.receive(\.presented)
    await store.send(\.launcher.delegate.open, "garden") {
      $0.presentationChanges = 2
    }
    await store.receive(\.presented) {
      $0.openApplet = OpenApplet(id: "garden")
    }
    await store.send(\.closeTip.view.appletAppeared)

    #expect(progress == CloseTipProgress(opens: 1, hasClosedWithSwipe: true))
  }

  @Test func closingInAnotherWayKeepsTheTip() async {
    let store = makeStore()

    await store.send(\.closeTip.view.appletAppeared) {
      $0.closeTip.isShowing = true
    }
    await store.send(\.view.closeCommand) {
      $0.closeTip.isShowing = false
      $0.openApplet = nil
      $0.presentationChanges = 1
    }
    await store.receive(\.presented)
    await store.send(\.launcher.delegate.open, "garden") {
      $0.presentationChanges = 2
    }
    await store.receive(\.presented) {
      $0.openApplet = OpenApplet(id: "garden")
    }
    await store.send(\.closeTip.view.appletAppeared) {
      $0.closeTip.isShowing = true
    }

    #expect(progress == CloseTipProgress(opens: 2, hasClosedWithSwipe: false))
  }

  @Test func aSwipeBeforeTheThresholdKeepsTheTip() async {
    let store = makeStore()

    await store.send(\.closeTip.view.appletAppeared) {
      $0.closeTip.isShowing = true
    }
    await store.send(\.view.closeSwipeEnded, CloseSwipe(distance: 100, screenHeight: 800))

    #expect(progress == CloseTipProgress(opens: 1, hasClosedWithSwipe: false))
  }

  @Test func gotItHidesTheTipForThisOpenOnly() async {
    let store = makeStore()

    await store.send(\.closeTip.view.appletAppeared) {
      $0.closeTip.isShowing = true
    }
    await store.send(\.closeTip.view.gotItTapped) {
      $0.closeTip.isShowing = false
    }
    await store.send(\.closeTip.view.appletAppeared) {
      $0.closeTip.isShowing = true
    }

    #expect(progress.opens == 2)
  }

  @Test func settingsShowsTheTipAgain() async throws {
    try shellStore.set(CloseTipProgress(opens: 2, hasClosedWithSwipe: true), forKey: CloseTipProgress.key)
    var state = AppFeature.State()
    state.launcher.destination = .settings(SettingsFeature.State())
    let store = makeStore(state)

    await store.send(\.launcher.destination.settings.view.showCloseTipAgainTapped) {
      $0.launcher.destination?.modify(\.settings) { $0.hasResetCloseTip = true }
    }
    #expect(progress == CloseTipProgress())

    await store.send(\.launcher.destination.dismiss) {
      $0.launcher.destination = nil
    }
    await store.send(\.launcher.delegate.open, "garden") {
      $0.presentationChanges = 1
    }
    await store.receive(\.presented) {
      $0.openApplet = OpenApplet(id: "garden")
    }
    await store.send(\.closeTip.view.appletAppeared) {
      $0.closeTip.isShowing = true
    }
  }

  @Test func settingsHasNoTipRowOnTheMac() async {
    let store = TestStore(initialState: LauncherFeature.State()) {
      LauncherFeature()
    } withDependencies: {
      $0.appletHost = host
      $0.currentPlatform = .mac
      $0.keyValueStore = shellStore
    }

    await store.send(\.view.settingsButtonTapped) {
      $0.destination = .settings(SettingsFeature.State(showsCloseTipRow: false))
    }
  }

  @Test func theTipNeverShowsOnTheMac() async {
    let store = makeStore(platform: .mac)

    await store.send(\.closeTip.view.appletAppeared)

    #expect(progress == CloseTipProgress())
  }

  @Test func anUnreadableCountCountsAsNoOpens() async throws {
    // Another type under the key, so it does not decode.
    try shellStore.set("not a count", forKey: CloseTipProgress.key)
    let store = makeStore()

    await store.send(\.closeTip.view.appletAppeared) {
      $0.closeTip.isShowing = true
    }

    #expect(progress.opens == 1)
  }
}
