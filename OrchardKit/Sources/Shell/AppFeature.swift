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
  }

  enum Action: ViewAction {
    case appletOpened(AppletID)
    case launcher(LauncherFeature.Action)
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
      case .appletOpened(let id):
        state.openApplet = OpenApplet(id: id)
        return .none

      case .launcher(.delegate(.open(let id))):
        // Exact here: an effect that changes `openApplet` later first cancels
        // this one, and one that ran earlier already changed it.
        let shown = state.openApplet?.id
        return .run { [host, logger] send in
          await MainActor.run {
            guard !Task.isCancelled else { return }
            do {
              try host.open(id)
              host.closeAll(except: id)
              // In the same main-actor turn, so the state never names an
              // applet whose session the host has closed.
              send(.appletOpened(id))
            } catch {
              // The applet on screen stays open.
              host.closeAll(except: shown)
              logger.error(
                "Could not open \(id.rawValue, privacy: .public): \(String(describing: error), privacy: .public)"
              )
            }
          }
        }
        .cancellable(id: CancelID.presentation, cancelInFlight: true)

      case .launcher:
        return .none

      case .view(.openAppletChanged(.some)):
        // Only the store opens an applet.
        return .none

      case .view(.closeButtonTapped), .view(.openAppletChanged(.none)):
        guard state.openApplet != nil else { return .none }
        state.openApplet = nil
        return .run { [host] _ in
          await MainActor.run {
            // A later open cancels this, so it never closes the applet it shows.
            guard !Task.isCancelled else { return }
            host.closeAll(except: nil)
          }
        }
        .cancellable(id: CancelID.presentation, cancelInFlight: true)
      }
    }
  }

  /// The effects that open and close applets. Each one cancels the one before,
  /// and runs its host calls in one main-actor turn, so the host's sessions
  /// always follow the latest change of `openApplet`.
  private enum CancelID { case presentation }
}

/// The applet that is open, by id.
struct OpenApplet: Equatable, Identifiable, Sendable {
  var id: AppletID
}
