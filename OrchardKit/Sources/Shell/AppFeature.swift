import AppletKit
import ComposableArchitecture
import Platform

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
        let previous = state.openApplet?.id
        return .run { [host, logger] send in
          do {
            try await MainActor.run {
              if let previous, previous != id { host.close(previous) }
              try host.open(id)
            }
            await send(.appletOpened(id))
          } catch {
            logger.error(
              "Could not open \(id.rawValue, privacy: .public): \(String(describing: error), privacy: .public)"
            )
          }
        }

      case .launcher:
        return .none

      case .view(.openAppletChanged(.some)):
        // Only the store opens an applet.
        return .none

      case .view(.closeButtonTapped), .view(.openAppletChanged(.none)):
        guard let id = state.openApplet?.id else { return .none }
        state.openApplet = nil
        return .run { [host] _ in
          await host.close(id)
        }
      }
    }
  }
}

/// The applet that is open, by id.
struct OpenApplet: Equatable, Identifiable, Sendable {
  var id: AppletID
}
