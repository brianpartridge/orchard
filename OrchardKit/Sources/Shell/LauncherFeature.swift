import AppletKit
import ComposableArchitecture

/// The first screen: every applet that the user can open.
@Reducer struct LauncherFeature {
  @ObservableState struct State: Equatable {
    var applets: [AppletID] = []
  }

  enum Action {}

  var body: some Reducer<State, Action> {
    EmptyReducer()
  }
}
