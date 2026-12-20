import AppletKit
import ComposableArchitecture
import Foundation
@_spi(AppletHost) import Platform
import SwiftUI
import Testing
import URLRouting

@testable import Shell

@MainActor
@Suite struct DeepLinkRoutingTests {
  let log: HostLog
  let clock = TestClock()
  let host: AppletHost

  init() {
    let log = HostLog()
    self.log = log
    host = withDependencies {
      $0.hostLog = log
    } operation: {
      AppletHost { [AnyApplet(LibraryApplet.self), AnyApplet(AtticApplet.self)] }
    }
  }

  func makeStore(_ state: AppFeature.State = AppFeature.State()) -> TestStoreOf<AppFeature> {
    TestStore(initialState: state) {
      AppFeature()
    } withDependencies: {
      $0.appletHost = host
      $0.continuousClock = clock
      $0.currentPlatform = .iPhone
      $0.scopeToShell()
    }
  }

  func link(_ string: String) throws -> URL {
    try #require(URL(string: string))
  }

  /// A store with library open from its link, as on a cold start.
  func storeShowingLibrary() async throws -> TestStoreOf<AppFeature> {
    let store = makeStore()
    await store.send(\.view.openURL, try link("orchard://library")) {
      $0.presentationChanges = 1
    }
    await store.receive(\.presented) {
      $0.openApplet = OpenApplet(id: "library")
    }
    return store
  }

  /// Lets the banner's four seconds pass.
  func bannerTimesOut(_ store: TestStoreOf<AppFeature>) async {
    await clock.advance(by: .seconds(4))
    await store.receive(\.bannerTimerEnded) {
      $0.isShowingUnrecognizedLink = false
    }
  }

  @Test func theLauncherLinkClosesTheApplet() async throws {
    let store = try await storeShowingLibrary()

    await store.send(\.view.openURL, try link("orchard://")) {
      $0.openApplet = nil
      $0.presentationChanges = 2
    }
    await store.receive(\.presented)

    #expect(host.view(for: "library") == nil)
  }

  @Test func aLinkClosesSettings() async throws {
    var state = AppFeature.State()
    state.launcher.destination = .settings(SettingsFeature.State())
    let store = makeStore(state)

    await store.send(\.view.openURL, try link("orchard://library")) {
      $0.launcher.destination = nil
      $0.presentationChanges = 1
    }
    await store.receive(\.presented) {
      $0.openApplet = OpenApplet(id: "library")
    }
  }

  @Test func aLinkClosesAnAppletsInfo() async throws {
    var state = AppFeature.State()
    state.launcher.destination = .info(AppletInfoFeature.State(tile: Tile(LibraryApplet.manifest)))
    let store = makeStore(state)

    await store.send(\.view.openURL, try link("orchard://library")) {
      $0.launcher.destination = nil
      $0.presentationChanges = 1
    }
    await store.receive(\.presented) {
      $0.openApplet = OpenApplet(id: "library")
    }
  }

  @Test func opensTheAppletThenSendsTheRoute() async throws {
    // A new host and store, as on a cold start: nothing is prepared yet.
    let store = makeStore()

    await store.send(\.view.openURL, try link("orchard://library/book/7?page=2")) {
      $0.presentationChanges = 1
    }
    await store.receive(\.presented) {
      $0.openApplet = OpenApplet(id: "library")
    }

    #expect(log.events == ["session library", "link library book/7?page=2"])
    #expect(host.view(for: "library") != nil)
  }

  @Test func aLinkToTheOpenAppletReachesItsSession() async throws {
    let store = try await storeShowingLibrary()

    await store.send(\.view.openURL, try link("orchard://library/book/7")) {
      $0.presentationChanges = 2
    }
    await store.receive(\.presented)

    #expect(log.events == ["session library", "link library ", "link library book/7"])
  }

  @Test func anUnknownAppletShowsTheBanner() async throws {
    let store = try await storeShowingLibrary()

    await store.send(\.view.openURL, try link("orchard://retired/today")) {
      $0.presentationChanges = 2
    }
    // The launcher, as for any link that the shell cannot follow.
    await store.receive(\.presented) {
      $0.openApplet = nil
    }
    await store.receive(\.linkNotRecognized) {
      $0.isShowingUnrecognizedLink = true
    }
    await bannerTimesOut(store)

    #expect(host.view(for: "library") == nil)
    #expect(log.events == ["session library", "link library "])
  }

  @Test func aMalformedLinkShowsTheBanner() async throws {
    let store = makeStore()

    await store.send(\.view.openURL, try link("orchard://1library/book/7")) {
      $0.isShowingUnrecognizedLink = true
      $0.presentationChanges = 1
    }
    await store.receive(\.presented)
    await bannerTimesOut(store)

    #expect(log.events.isEmpty)
  }

  @Test func anUnknownRouteShowsTheBannerInTheApplet() async throws {
    let store = makeStore()

    await store.send(\.view.openURL, try link("orchard://library/shelf")) {
      $0.presentationChanges = 1
    }
    await store.receive(\.presented) {
      $0.openApplet = OpenApplet(id: "library")
    }
    await store.receive(\.linkNotRecognized) {
      $0.isShowingUnrecognizedLink = true
    }
    await bannerTimesOut(store)

    #expect(log.events == ["session library", "refused library shelf"])
    #expect(host.view(for: "library") != nil)
  }

  @Test func anUnknownIDShowsTheBanner() async throws {
    let store = makeStore()
    let listening = await store.send(\.view.task)

    await store.send(\.view.openURL, try link("orchard://library/book/missing")) {
      $0.presentationChanges = 1
    }
    await store.receive(\.presented) {
      $0.openApplet = OpenApplet(id: "library")
    }
    // The applet's own report, through its context.
    await store.receive(\.linkNotRecognized) {
      $0.isShowingUnrecognizedLink = true
    }
    await bannerTimesOut(store)
    await listening.cancel()

    #expect(log.events == ["session library", "link library book/missing"])
  }

  @Test func aReportBeforeTheShellListensIsKept() async throws {
    let store = makeStore()

    host.linkReports.report()
    let listening = await store.send(\.view.task)

    await store.receive(\.linkNotRecognized) {
      $0.isShowingUnrecognizedLink = true
    }
    await bannerTimesOut(store)
    await listening.cancel()
  }

  @Test func aSecondReportRestartsTheBanner() async {
    let store = makeStore()

    await store.send(\.linkNotRecognized) {
      $0.isShowingUnrecognizedLink = true
    }
    await clock.advance(by: .seconds(3))
    await store.send(\.linkNotRecognized)
    await clock.advance(by: .seconds(3))
    await bannerTimesOut(store)
  }

  @Test func aLinkDuringOpeningWaits() async throws {
    let store = makeStore()
    // The tap's change runs before the link's change, or the host skips it.
    store.exhaustivity = .off

    await store.send(\.launcher.delegate.open, "library")
    await store.send(\.view.openURL, try link("orchard://library/book/7"))
    await store.finish()
    await store.skipReceivedActions(strict: false)

    #expect(store.state.openApplet == OpenApplet(id: "library"))
    #expect(store.state.isShowingUnrecognizedLink == false)
    #expect(log.events.filter { $0.hasPrefix("session") } == ["session library"])
    #expect(log.events.last == "link library book/7")
  }

  @Test func aHiddenAppletOpens() async throws {
    let store = makeStore()

    await store.send(\.view.openURL, try link("orchard://attic")) {
      $0.presentationChanges = 1
    }
    await store.receive(\.presented) {
      $0.openApplet = OpenApplet(id: "attic")
    }

    #expect(log.events == ["session attic", "link attic "])
  }
}

// MARK: - Test applets

/// An applet with routes: its root and `book/<id>`. It has no book `missing`.
private enum LibraryApplet: Applet {
  static let manifest = AppletManifest(
    id: "library",
    displayName: "Library",
    symbol: "books.vertical",
    tint: .brown
  )

  static func makeSession() -> AppletSession<Text> {
    @Dependency(\.hostLog) var log
    @Dependency(\.appletContext) var context
    log.record("session library")
    return AppletSession(rootView: Text(verbatim: "Library")) { request in
      let path = request.path.joined(separator: "/")
      let page = request.query["page"]?.first.flatMap(\.self).map { "?page=\($0)" } ?? ""
      switch request.path.first {
      case nil, "book":
        log.record("link library \(path)\(page)")
        if path == "book/missing" {
          context.reportUnrecognizedLink()
        }
        return true
      default:
        log.record("refused library \(path)")
        return false
      }
    }
  }
}

/// A hidden applet: no tile, but its links work.
private enum AtticApplet: Applet {
  static let manifest = AppletManifest(
    id: "attic",
    displayName: "Attic",
    symbol: "shippingbox",
    tint: .gray,
    visibility: .hidden
  )

  static func makeSession() -> AppletSession<Text> {
    @Dependency(\.hostLog) var log
    log.record("session attic")
    return AppletSession(rootView: Text(verbatim: "Attic")) { request in
      log.record("link attic \(request.path.joined(separator: "/"))")
      return request.path.isEmpty
    }
  }
}
