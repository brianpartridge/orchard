import ComposableArchitecture

/// The list of counters. It is empty until Counter keeps data.
@Reducer struct RootFeature {
  @ObservableState struct State: Equatable {}

  enum Action {
    /// A link opened Counter at `route`.
    case open(CounterRoute)
  }

  var body: some Reducer<State, Action> {
    Reduce { _, action in
      switch action {
      case .open(.root):
        return .none
      }
    }
  }
}
