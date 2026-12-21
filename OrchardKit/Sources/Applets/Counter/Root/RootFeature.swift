import ComposableArchitecture

/// The list of counters. It is empty until the list screen comes.
@Reducer struct RootFeature {
  @ObservableState struct State: Equatable {
    /// Whether Counter's database opened. When it did not, the screen says that the data is safe.
    var databaseStatus = CounterDatabaseStatus.open
  }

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
