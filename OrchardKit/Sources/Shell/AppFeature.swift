import AppletKit
import ComposableArchitecture
import Platform
import os

/// The root of the app: the launcher, and the one applet that is open over it.
@Reducer struct AppFeature {
  @ObservableState struct State: Equatable {
    var launcher = LauncherFeature.State()
    /// The applet shown full screen. One applet is open at a time.
    var openApplet: OpenApplet?
    /// How many times the reducer has asked the host to change the applet on
    /// screen. Each request carries its number, and the host skips one that
    /// is older than a request it already ran.
    var presentationChanges = 0
  }

  enum Action: ViewAction {
    case launcher(LauncherFeature.Action)
    /// The host ran change number `change`, and `AppletID` is on screen now.
    case presented(AppletID?, change: Int)
    case view(View)

    @CasePathable
    enum View: Equatable {
      case closeButtonTapped
      /// The presentation changed outside the store, as when the system
      /// dismisses a sheet on macOS.
      case openAppletChanged(OpenApplet?)
    }
  }

  @Dependency(\.appletHost) var host
  @Dependency(\.appletLogger) var logger

  var body: some Reducer<State, Action> {
    Scope(\.launcher, action: \.launcher) {
      LauncherFeature()
    }
    Reduce { state, action in
      switch action {
      case .launcher(.delegate(.open(let id))):
        return present(id, &state)

      case .launcher:
        return .none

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
      }
    }
  }

  /// Asks the host to make `target` the applet on screen, or to end every
  /// session with `nil`.
  private func present(_ target: AppletID?, _ state: inout State) -> Effect<Action> {
    state.presentationChanges += 1
    let change = state.presentationChanges
    // An applet on screen stays when the next one cannot open. After a close,
    // nothing stays.
    let keepShown = state.openApplet != nil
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
        // In the same main-actor turn as the host's change, so the state never
        // names an applet without a session.
        send(.presented(result.shown, change: change))
      }
    }
  }
}

/// The applet that is open, by id.
struct OpenApplet: Equatable, Identifiable, Sendable {
  var id: AppletID
}
