import ComposableArchitecture

/// The three tabs of Quotes. Each tab is empty until its screen comes.
@Reducer struct RootFeature {
  enum Tab: Equatable, Sendable {
    case today
    case history
    case settings
  }

  @ObservableState struct State: Equatable {
    /// Whether Quotes' database opened. When it did not, the screen says that the data is safe.
    var databaseStatus: QuotesDatabaseStatus
    var tab: Tab = .today
  }

  enum Action: ViewAction {
    /// A link opened Quotes at `route`.
    case open(QuotesRoute)
    case view(View)

    @CasePathable
    enum View {
      case tabSelected(Tab)
    }
  }

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .open(.root):
        state.tab = .today
        return .none

      case .view(.tabSelected(let tab)):
        state.tab = tab
        return .none
      }
    }
  }
}
