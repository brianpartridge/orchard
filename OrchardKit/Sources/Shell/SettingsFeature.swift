import ComposableArchitecture

/// Orchard's Settings: a list of pages, each pushed on a stack.
@Reducer struct SettingsFeature {
  @ObservableState struct State: Equatable {
    var path = StackState<Path.State>()
  }

  enum Action: ViewAction {
    case path(StackActionOf<Path>)
    case view(View)

    @CasePathable
    enum View: Equatable {
      case doneButtonTapped
    }
  }

  @Reducer enum Path {
    case about(AboutFeature)
    case data(DataFeature)
  }

  @Dependency(\.dismiss) var dismiss

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .path:
        return .none

      case .view(.doneButtonTapped):
        return .run { [dismiss] _ in await dismiss() }
      }
    }
    .forEach(\.path, action: \.path)
  }
}

extension SettingsFeature.Path.State: Equatable {}
