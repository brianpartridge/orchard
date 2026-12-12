import ComposableArchitecture

/// The root of the app: the launcher, and later everything it opens.
@Reducer struct AppFeature {
  @ObservableState struct State: Equatable {
    var launcher = LauncherFeature.State()
  }

  enum Action {
    case launcher(LauncherFeature.Action)
  }

  var body: some Reducer<State, Action> {
    Scope(\.launcher, action: \.launcher) {
      LauncherFeature()
    }
  }
}
