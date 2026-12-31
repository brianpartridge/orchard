import AppletKit
import ComposableArchitecture
import Foundation
@_spi(AppletHost) import Platform
import URLRouting
import os

/// The root of the app: the launcher, the one applet that is open over it, and
/// the router for `orchard://` links.
@Reducer struct AppFeature {
  @ObservableState struct State: Equatable {
    var launcher = LauncherFeature.State()
    /// The applet shown full screen. One applet is open at a time.
    var openApplet: OpenApplet?
    /// How many times the reducer has asked the host to change the applet on
    /// screen. Each request carries its number, and the host skips one that
    /// is older than a request it already ran.
    var presentationChanges = 0
    /// Whether the "Link not recognized" banner shows.
    var isShowingUnrecognizedLink = false
    /// The swipe up from the bottom edge, while the finger is down.
    var closeSwipe: CloseSwipe?
    var closeTip = CloseTipFeature.State()

    /// Whether the close tip shows: not while the swipe goes on, so it never
    /// covers the swipe's label.
    var isShowingCloseTip: Bool { closeTip.isShowing && closeSwipe == nil }
  }

  enum Action: ViewAction {
    /// The applets' badge counts, by raw id, when the app launched or after a change.
    case badgeCountsChanged([String: Int])
    /// The banner's time is up.
    case bannerTimerEnded
    case closeTip(CloseTipFeature.Action)
    /// The shell exists, before launch ends. It listens for notification
    /// taps and badge counts from now on, and registers for CloudKit's silent
    /// pushes when an applet syncs. Only ``OrchardShell`` sends it, once.
    case launched
    case launcher(LauncherFeature.Action)
    /// A link, or the item it names, was not recognised.
    case linkNotRecognized
    /// The user tapped one of Orchard's notifications, also on a cold start.
    case notificationTapped(NotificationTap)
    /// The host ran change number `change`, and `AppletID` is on screen now.
    case presented(AppletID?, change: Int)
    case view(View)

    @CasePathable
    enum View: Equatable {
      /// Every way to close the applet but the swipe: the Mac's title bar
      /// button and File menu, ⌘W, Esc, and VoiceOver's scrub and action.
      case closeCommand
      /// The swipe up from the bottom edge moved.
      case closeSwipeChanged(CloseSwipe)
      /// The finger let go. Past the threshold, the applet closes.
      case closeSwipeEnded(CloseSwipe)
      /// The system took the swipe, as for a call. The applet stays.
      case closeSwipeCancelled
      /// The system gave the app a link, also on a cold start.
      case openURL(URL)
      /// The app's window appeared. Its reports of unrecognised links last as
      /// long as the window.
      case task
    }
  }

  enum CancelID {
    case banner
  }

  /// How long the banner shows.
  static let bannerDuration: Duration = .seconds(4)

  @Dependency(\.appletHost) var host
  @Dependency(\.appletLogger) var logger
  @Dependency(\.cloudAccount) var cloudAccount
  @Dependency(\.continuousClock) var clock
  @Dependency(\.remoteNotifications) var remoteNotifications
  /// The shell's own suite, not an applet's.
  @Dependency(\.keyValueStore) var shellSettings
  @Dependency(\.shellNotifications) var notifications

  var body: some Reducer<State, Action> {
    Scope(\.launcher, action: \.launcher) {
      LauncherFeature()
    }
    Scope(\.closeTip, action: \.closeTip) {
      CloseTipFeature()
    }
    Reduce { state, action in
      switch action {
      case .badgeCountsChanged(let counts):
        state.launcher.badgeCounts = counts
        return .none

      case .bannerTimerEnded:
        state.isShowingUnrecognizedLink = false
        return .none

      case .closeTip:
        return .none

      case .launched:
        // Both streams start here, before launch ends, so that nothing waits
        // for an effect to start. The taps keep a cold-start tap until now.
        let taps = notifications.taps()
        let badgeCounts = host.badges.changes()
        return .merge(
          .run { send in
            for await tap in taps {
              await send(.notificationTapped(tap))
            }
          },
          .run { [cloudAccount, host, logger, notifications, remoteNotifications] send in
            let manifests = await host.manifests
            // CloudKit's silent pushes need the registration, when an applet
            // syncs and the build has CloudKit. It reads only the manifests
            // and `Info.plist`: no account status, and no applet opens. It
            // runs before the first badge counts, so it has run once they show.
            if cloudAccount.isEnabledInThisBuild(), manifests.contains(where: \.syncsWithICloud) {
              await remoteNotifications.register()
            }
            let known = Set(manifests.map(\.id.rawValue))
            // One change at a time, so an older sum never replaces a newer one.
            for await counts in badgeCounts {
              await send(.badgeCountsChanged(counts))
              do {
                try await notifications.setBadgeCount(BadgeCounts.sum(of: counts, among: known))
              } catch {
                logger.error("Could not set the app badge: \(String(describing: error), privacy: .public)")
              }
            }
          }
        )

      case .launcher(.delegate(.open(let id))):
        return present(id, &state)

      case .launcher:
        return .none

      case .linkNotRecognized:
        return showBanner(&state)

      case .notificationTapped(let tap):
        // The same router as `orchard://` links. A notification without a
        // link opens the launcher.
        guard let link = tap.link else { return open(.launcher, &state) }
        return open(DeepLink(url: link), &state)

      case .presented(let id, let change):
        // The host matches `id` now. A late change leaves the launcher alone
        // when the user closed the applet: a newer change has not run yet, or
        // the host would have skipped this one, and that change reports too.
        guard change == state.presentationChanges || state.openApplet != nil else {
          return .none
        }
        if id != state.openApplet?.id {
          // Another applet, or none, so no swipe goes on.
          state.closeSwipe = nil
        }
        state.openApplet = id.map(OpenApplet.init)
        return .none

      case .view(.closeCommand):
        return close(&state)

      case .view(.closeSwipeChanged(let swipe)):
        guard state.openApplet != nil else { return .none }
        state.closeSwipe = swipe
        return .none

      case .view(.closeSwipeEnded(let swipe)):
        state.closeSwipe = nil
        guard state.openApplet != nil, swipe.isPastThreshold else { return .none }
        // Only the swipe stops the tip, because only it shows that the user knows it.
        var progress = CloseTipProgress.load(from: shellSettings)
        if !progress.hasClosedWithSwipe {
          progress.hasClosedWithSwipe = true
          progress.save(to: shellSettings, logger: logger)
        }
        return close(&state)

      case .view(.closeSwipeCancelled):
        state.closeSwipe = nil
        return .none

      case .view(.openURL(let url)):
        return open(DeepLink(url: url), &state)

      case .view(.task):
        return .run { [reports = host.linkReports] send in
          for await _ in reports.reports() {
            await send(.linkNotRecognized)
          }
        }
      }
    }
  }

  /// Closes the open applet and shows the launcher. Every way to close ends here.
  private func close(_ state: inout State) -> Effect<Action> {
    guard state.openApplet != nil else { return .none }
    state.openApplet = nil
    state.closeSwipe = nil
    state.closeTip.isShowing = false
    return present(nil, &state)
  }

  /// Follows a link. `nil` is a link that did not parse.
  private func open(_ link: DeepLink?, _ state: inout State) -> Effect<Action> {
    // Settings and an applet's info are sheets on the launcher, and the
    // applet cannot show over them.
    state.launcher.destination = nil
    // The link changes the screen, so a swipe that is going on ends. Its
    // recognizer may never report the end.
    state.closeSwipe = nil
    switch link {
    case .launcher:
      // Always a change, so that it also overtakes an open that has not run yet.
      state.openApplet = nil
      return present(nil, &state)

    case .applet(let id, let request):
      return present(id, sending: request, &state)

    case nil:
      // The launcher, as for an applet that this build does not have.
      state.openApplet = nil
      return .merge(present(nil, &state), showBanner(&state))
    }
  }

  /// Shows the banner for ``bannerDuration``. A new report starts it again.
  private func showBanner(_ state: inout State) -> Effect<Action> {
    state.isShowingUnrecognizedLink = true
    return .run { [clock] send in
      try await clock.sleep(for: Self.bannerDuration)
      await send(.bannerTimerEnded)
    }
    .cancellable(id: CancelID.banner, cancelInFlight: true)
  }

  /// Asks the host to make `target` the applet on screen, or to end every
  /// session with `nil`. With `link`, the host then gives it to `target`.
  private func present(
    _ target: AppletID?,
    sending link: URLRequestData? = nil,
    _ state: inout State
  ) -> Effect<Action> {
    state.presentationChanges += 1
    let change = state.presentationChanges
    // A tap keeps the applet on screen when the next one cannot open. A link
    // that cannot open its applet shows the launcher, and after a close
    // nothing stays.
    let keepShown = link == nil && state.openApplet != nil
    return .run { [host, logger] send in
      await MainActor.run {
        guard let result = host.present(target, change: change, keepingShownOnFailure: keepShown) else {
          return
        }
        if let target, let error = result.error {
          logger.error(
            "Could not open \(target.rawValue, privacy: .public): \(String(describing: error), privacy: .public)"
          )
        }
        // Before the state names the applet, so that it shows the screen of
        // the link from the start.
        var recognized = true
        if let target, let link {
          if result.shown == target {
            do {
              recognized = try host.send(link, to: target)
            } catch {
              logger.error(
                "Could not give \(target.rawValue, privacy: .public) its link: \(String(describing: error), privacy: .public)"
              )
              recognized = false
            }
          } else {
            recognized = false
          }
        }
        // In the same main-actor turn as the host's change, so the state never
        // names an applet without a session.
        send(.presented(result.shown, change: change))
        if !recognized {
          send(.linkNotRecognized)
        }
      }
    }
  }
}

/// The applet that is open, by id.
struct OpenApplet: Equatable, Identifiable, Sendable {
  var id: AppletID
}

/// How far the swipe up from the bottom edge has gone, in points.
struct CloseSwipe: Equatable, Sendable {
  /// How far up the finger moved from where it went down. Down is negative.
  var distance: Double
  /// The height of the screen.
  var screenHeight: Double

  /// The part of the screen height that the swipe must pass to close the applet.
  static let threshold = 0.25

  /// Whether letting go now closes the applet.
  var isPastThreshold: Bool {
    screenHeight > 0 && distance >= screenHeight * Self.threshold
  }

  /// How far the swipe has gone, from 0 to 1, where 1 is the whole height.
  var progress: Double {
    guard screenHeight > 0 else { return 0 }
    return min(max(distance / screenHeight, 0), 1)
  }
}
