import ComposableArchitecture

/// The root of HomeKit Browser. It shows Loading until it follows HomeKit's
/// homes, which a later ticket adds.
@Reducer struct RootFeature {
  /// What the root shows.
  enum Content: Equatable, Sendable {
    /// HomeKit has not answered yet.
    case loading
  }

  @ObservableState struct State: Equatable {
    var content: Content = .loading
  }

  enum Action {
    /// A link opened HomeKit Browser at `route`.
    case open(HomeKitBrowserRoute)
  }

  var body: some Reducer<State, Action> {
    Reduce { _, action in
      switch action {
      case .open(.root):
        // The root link keeps what is open, such as a snapshot and the selection.
        return .none
      }
    }
  }
}
