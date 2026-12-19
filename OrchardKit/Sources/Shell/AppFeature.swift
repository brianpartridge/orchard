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
    /// How many times the reducer has asked the host to change which applet
    /// is open. Each request carries its number. The host runs only one that
    /// is newer than every request it ran before, and the reducer takes a
    /// result only from the newest request.
    var presentationChanges = 0
  }

  enum Action: ViewAction {
    /// The host opened the applet, in change number `change`.
    case appletOpened(AppletID, change: Int)
    /// The host could not open the applet of change number `change`.
    case appletOpenFailed(change: Int)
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
      case .appletOpened(let id, let change):
        // A newer change has not run yet, or the host would have skipped this
        // one. When it runs, it makes the host match the state.
        guard change == state.presentationChanges else { return .none }
        state.openApplet = OpenApplet(id: id)
        return .none

      case .appletOpenFailed(let change):
        guard change == state.presentationChanges else { return .none }
        // No newer change exists, so the state is exact: the host keeps only
        // the applet on screen, if any.
        return closeAll(except: state.openApplet?.id, &state)

      case .launcher(.delegate(.open(let id))):
        state.presentationChanges += 1
        let change = state.presentationChanges
        return .run { [host, logger] send in
          await MainActor.run {
            host.present(change: change) {
              do {
                try host.open(id)
                host.closeAll(except: id)
                // In the same main-actor turn, so the state never names an
                // applet whose session the host has closed.
                send(.appletOpened(id, change: change))
              } catch {
                logger.error(
                  "Could not open \(id.rawValue, privacy: .public): \(String(describing: error), privacy: .public)"
                )
                send(.appletOpenFailed(change: change))
              }
            }
          }
        }

      case .launcher:
        return .none

      case .view(.openAppletChanged(.some)):
        // Only the store opens an applet.
        return .none

      case .view(.closeButtonTapped), .view(.openAppletChanged(.none)):
        guard state.openApplet != nil else { return .none }
        state.openApplet = nil
        return closeAll(except: nil, &state)
      }
    }
  }

  /// Asks the host to end every session except that of `id`.
  private func closeAll(except id: AppletID?, _ state: inout State) -> Effect<Action> {
    state.presentationChanges += 1
    let change = state.presentationChanges
    return .run { [host] _ in
      await MainActor.run {
        host.present(change: change) {
          host.closeAll(except: id)
        }
      }
    }
  }
}

/// The applet that is open, by id.
struct OpenApplet: Equatable, Identifiable, Sendable {
  var id: AppletID
}
