import AppletKit
import ComposableArchitecture
import Foundation
@_spi(AppletHost) import Platform
import SwiftUI
import Testing

@testable import Shell

@MainActor
@Suite struct NotificationShellTests {
  let log = HostLog()
  let notifications = NotificationRecorder()
  let host: AppletHost

  init() {
    let log = log
    let client = notifications.client
    host = withDependencies {
      $0.hostLog = log
      $0.shellNotifications = client
    } operation: {
      Self.makeHost()
    }
  }

  /// A host with the two test applets, in the test's dependencies.
  static func makeHost() -> AppletHost {
    AppletHost { [AnyApplet(AlmanacApplet.self), AnyApplet(TallyApplet.self)] }
  }

  func makeStore(_ state: AppFeature.State = AppFeature.State()) -> TestStoreOf<AppFeature> {
    TestStore(initialState: state) {
      AppFeature()
    } withDependencies: {
      $0.appletHost = host
      $0.currentPlatform = .iPhone
      $0.shellNotifications = notifications.client
      $0.scopeToShell()
    }
  }

  /// A store that has launched, and has set the app badge from the saved counts.
  func launchedStore(
    _ state: AppFeature.State = AppFeature.State()
  ) async -> (TestStoreOf<AppFeature>, TestStoreTask) {
    let store = makeStore(state)
    let listening = await store.send(.launched)
    await store.receive(\.badgeCountsChanged, [:])
    return (store, listening)
  }

  /// What the applet `id` does to set its own count.
  func setBadgeCount(_ count: Int, in id: AppletID) async throws {
    try await host.withScope(of: id) {
      @Dependency(\.appletContext) var context
      context.setBadgeCount(count)
    }
  }

  @Test func aTapGoesThroughTheRouter() async {
    let (store, listening) = await launchedStore()

    notifications.tap("orchard://almanac/day/2026-12-12")

    await store.receive(\.notificationTapped) {
      $0.presentationChanges = 1
    }
    await store.receive(\.presented) {
      $0.openApplet = OpenApplet(id: "almanac")
    }
    await listening.cancel()

    #expect(log.events == ["session almanac", "link almanac day/2026-12-12"])
  }

  @Test func aTapBeforeLaunchIsKept() async {
    let store = makeStore()
    // The tap and the saved badge counts reach the store in either order.
    store.exhaustivity = .off

    // A cold start: the system gives the tap before the store listens.
    notifications.tap("orchard://almanac/day/2026-12-12")
    let listening = await store.send(.launched)
    await store.receive(\.presented)
    await listening.cancel()

    #expect(store.state.openApplet == OpenApplet(id: "almanac"))
    #expect(log.events == ["session almanac", "link almanac day/2026-12-12"])
  }

  @Test func aNotificationWithNoLinkOpensTheLauncher() async {
    let (store, listening) = await launchedStore(
      AppFeature.State(openApplet: OpenApplet(id: "almanac"))
    )

    notifications.tap(nil)

    await store.receive(\.notificationTapped) {
      $0.openApplet = nil
      $0.presentationChanges = 1
    }
    await store.receive(\.presented)
    await listening.cancel()

    #expect(store.state.isShowingUnrecognizedLink == false)
    #expect(host.view(for: "almanac") == nil)
  }

  @Test func aNotificationWithABadLinkShowsTheBanner() async {
    let clock = TestClock()
    let store = makeStore()
    store.dependencies.continuousClock = clock
    let listening = await store.send(.launched)
    await store.receive(\.badgeCountsChanged, [:])

    notifications.tap("orchard://1almanac/day")

    await store.receive(\.notificationTapped) {
      $0.isShowingUnrecognizedLink = true
      $0.presentationChanges = 1
    }
    await store.receive(\.presented)
    await clock.advance(by: AppFeature.bannerDuration)
    await store.receive(\.bannerTimerEnded) {
      $0.isShowingUnrecognizedLink = false
    }
    await listening.cancel()

    #expect(log.events.isEmpty)
  }

  @Test func launchDoesNotAskForPermission() async {
    // The shell's own store does not wait for its effects, so run them in a
    // test store first. The recorders fail the test when anything asks.
    let (store, listening) = await launchedStore()
    await listening.cancel()
    #expect(store.state.openApplet == nil)

    // Its own recorder: the taps are one stream with one reader.
    let launch = NotificationRecorder()
    let shell = withDependencies {
      $0.appletHost = host
      $0.shellNotifications = launch.client
    } operation: {
      OrchardShell()
    }
    _ = shell.rootView

    #expect(launch.delegates == 1)
    #expect(launch.authorizationRequests == 0)
    #expect(notifications.authorizationRequests == 0)
    #expect(log.events.isEmpty)
  }

  @Test func anAppletAsksThroughTheShell() async throws {
    let notifications = NotificationRecorder(grantsPermission: true)
    let host = withDependencies {
      $0.shellNotifications = notifications.client
    } operation: {
      Self.makeHost()
    }

    let granted = try await host.withScope(of: "almanac") {
      @Dependency(\.appletContext) var context
      return await context.requestNotificationPermission()
    }

    #expect(granted)
    #expect(notifications.authorizationRequests == 1)
  }

  @Test func aGrantSetsTheBadgeAgain() async throws {
    let notifications = NotificationRecorder(grantsPermission: true)
    let host = withDependencies {
      $0.shellNotifications = notifications.client
    } operation: {
      Self.makeHost()
    }
    let store = TestStore(initialState: AppFeature.State()) {
      AppFeature()
    } withDependencies: {
      $0.appletHost = host
      $0.currentPlatform = .iPhone
      $0.shellNotifications = notifications.client
      $0.scopeToShell()
    }
    let listening = await store.send(.launched)
    await store.receive(\.badgeCountsChanged, [:])
    try await host.withScope(of: "almanac") {
      @Dependency(\.appletContext) var context
      context.setBadgeCount(3)
    }
    await store.receive(\.badgeCountsChanged, ["almanac": 3]) {
      $0.launcher.badgeCounts = ["almanac": 3]
    }

    // Before the grant, the system ignored the badge of 3.
    _ = try await host.withScope(of: "almanac") {
      @Dependency(\.appletContext) var context
      return await context.requestNotificationPermission()
    }

    await store.receive(\.badgeCountsChanged, ["almanac": 3])
    await listening.cancel()
    #expect(notifications.badges == [0, 3, 3])
  }

  @Test func anAppletOpensTheSystemSettings() async throws {
    try await host.withScope(of: "almanac") {
      @Dependency(\.appletContext) var context
      await context.openSystemSettings()
    }

    #expect(notifications.settingsOpened == 1)
  }

  @Test func theBadgeIsTheSum() async throws {
    let (store, listening) = await launchedStore()

    try await setBadgeCount(3, in: "almanac")
    await store.receive(\.badgeCountsChanged, ["almanac": 3]) {
      $0.launcher.badgeCounts = ["almanac": 3]
    }
    try await setBadgeCount(2, in: "tally")
    await store.receive(\.badgeCountsChanged, ["almanac": 3, "tally": 2]) {
      $0.launcher.badgeCounts = ["almanac": 3, "tally": 2]
    }
    await listening.cancel()

    #expect(notifications.badges == [0, 3, 5])
  }

  @Test func theSumIsRightAtLaunch() async throws {
    try await setBadgeCount(3, in: "almanac")
    try await setBadgeCount(2, in: "tally")
    // A relaunch: a new host with the same suites, and no applet open.
    let relaunched = withDependencies {
      $0.hostLog = log
      $0.shellNotifications = notifications.client
    } operation: {
      Self.makeHost()
    }
    let store = TestStore(initialState: AppFeature.State()) {
      AppFeature()
    } withDependencies: {
      $0.appletHost = relaunched
      $0.currentPlatform = .iPhone
      $0.shellNotifications = notifications.client
      $0.scopeToShell()
    }

    let listening = await store.send(.launched)
    await store.receive(\.badgeCountsChanged, ["almanac": 3, "tally": 2]) {
      $0.launcher.badgeCounts = ["almanac": 3, "tally": 2]
    }
    await listening.cancel()

    #expect(notifications.badges == [5])
    #expect(relaunched.view(for: "almanac") == nil)
  }

  @Test func aCountOfZeroRemovesTheApplet() async throws {
    let (store, listening) = await launchedStore()

    try await setBadgeCount(3, in: "almanac")
    await store.receive(\.badgeCountsChanged, ["almanac": 3]) {
      $0.launcher.badgeCounts = ["almanac": 3]
    }
    try await setBadgeCount(0, in: "almanac")
    await store.receive(\.badgeCountsChanged, [:]) {
      $0.launcher.badgeCounts = [:]
    }
    await listening.cancel()

    #expect(notifications.badges == [0, 3, 0])
  }

  @Test func anAppletThisBuildDoesNotHaveAddsNothing() async throws {
    host.badges.set(4, for: "retired")
    try await setBadgeCount(3, in: "almanac")
    let store = makeStore()

    let listening = await store.send(.launched)
    await store.receive(\.badgeCountsChanged, ["almanac": 3, "retired": 4]) {
      $0.launcher.badgeCounts = ["almanac": 3, "retired": 4]
    }
    await listening.cancel()

    #expect(notifications.badges == [3])
  }

  @Test func aTileShowsItsOwnCount() async throws {
    let (store, listening) = await launchedStore()

    try await setBadgeCount(3, in: "almanac")
    await store.receive(\.badgeCountsChanged, ["almanac": 3]) {
      $0.launcher.badgeCounts = ["almanac": 3]
    }
    await listening.cancel()

    #expect(store.state.launcher.badgeCount(for: "almanac") == 3)
    #expect(store.state.launcher.badgeCount(for: "tally") == 0)
  }

  @Test func eachAppletGetsItsOwnNotificationClient() async throws {
    let notification = AppletNotification(
      id: "day.2026-12-12",
      title: "Today",
      body: "A quote",
      dateComponents: DateComponents(year: 2026, month: 12, day: 12, hour: 8),
      link: try #require(URL(string: "orchard://almanac/day/2026-12-12"))
    )

    try await host.withScope(of: "almanac") {
      @Dependency(\.notifications) var client
      try await client.schedule(notification)
    }
    // Tally's manifest has no notification capability, so its budget is 0.
    await #expect(throws: NotificationClientError.overBudget(budget: 0)) {
      try await host.withScope(of: "tally") {
        @Dependency(\.notifications) var client
        try await client.schedule(notification)
      }
    }

    let almanac = try await host.withScope(of: "almanac") {
      @Dependency(\.notifications) var client
      return try await client.pending().map(\.id)
    }
    let tally = try await host.withScope(of: "tally") {
      @Dependency(\.notifications) var client
      return try await client.pending().map(\.id)
    }
    #expect(almanac == ["day.2026-12-12"])
    #expect(tally.isEmpty)
  }
}

// MARK: - Test applets

/// An applet with notifications and the route `day/<date>`.
private enum AlmanacApplet: Applet {
  static let manifest = AppletManifest(
    id: "almanac",
    displayName: "Almanac",
    symbol: "calendar",
    tint: .orange,
    capabilities: [.localNotifications(budget: 2)]
  )

  static func makeSession() -> AppletSession<Text> {
    @Dependency(\.hostLog) var log
    log.record("session almanac")
    return AppletSession(rootView: Text(verbatim: "Almanac")) { request in
      let path = request.path.joined(separator: "/")
      guard request.path.first == "day" else { return false }
      log.record("link almanac \(path)")
      return true
    }
  }
}

/// An applet without notifications.
private enum TallyApplet: Applet {
  static let manifest = AppletManifest(id: "tally", displayName: "Tally", symbol: "number", tint: .green)

  static func makeSession() -> AppletSession<Text> {
    AppletSession(rootView: Text(verbatim: "Tally")) { _ in false }
  }
}
