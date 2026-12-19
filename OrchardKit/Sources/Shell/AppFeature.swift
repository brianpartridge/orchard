import AppletKit
import ComposableArchitecture
import Foundation
import Platform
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
    /// Whether the "Link not recognised" banner shows.
    var isShowingUnrecognizedLink = false
  }

  enum Action: ViewAction {
    /// The banner's time is up.
    case bannerTimerEnded
    case launcher(LauncherFeature.Action)
    /// A link, or the item it names, was not recognised.
    case linkNotRecognized
    /// The host ran change number `change`, and `AppletID` is on screen now.
    case presented(AppletID?, change: Int)
    case view(View)

    @CasePathable
    enum View: Equatable {
      case closeButtonTapped
      /// The presentation changed outside the store, as when the system
      /// dismisses a sheet on macOS.
      case openAppletChanged(OpenApplet?)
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
  @Dependency(\.continuousClock) var clock

  var body: some Reducer<State, Action> {
    Scope(\.launcher, action: \.launcher) {
      LauncherFeature()
    }
    Reduce { state, action in
      switch action {
      case .bannerTimerEnded:
        state.isShowingUnrecognizedLink = false
        return .none

      case .launcher(.delegate(.open(let id))):
        return present(id, &state)

      case .launcher:
        return .none

      case .linkNotRecognized:
        return showBanner(&state)

      case .presented(let id, let change):
        // The host matches `id` now. A late change leaves the launcher alone
        // when the user closed the applet: a newer change has not run yet, or
        // the host would have skipped this one, and that change reports too.
        guard change == state.presentationChanges || state.openApplet != nil else {
          return .none
        }
        state.openApplet = id.map(OpenApplet.init)
        return .none

      case .view(.openAppletChanged(.some)):
        // Only the store opens an applet.
        return .none

      case .view(.closeButtonTapped), .view(.openAppletChanged(.none)):
        guard state.openApplet != nil else { return .none }
        state.openApplet = nil
        return present(nil, &state)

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

  /// Follows a link. `nil` is a link that did not parse.
  private func open(_ link: DeepLink?, _ state: inout State) -> Effect<Action> {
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
