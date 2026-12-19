import ComposableArchitecture

/// Settings, About: the version, the build number and the commit of this
/// build. One tap copies them, for a bug report.
@Reducer struct AboutFeature {
  @ObservableState struct State: Equatable {
    /// The values of this build, once the page has read them.
    var info: AppInfo?
    /// Whether Copy was tapped on this visit to the page.
    var didCopy = false
  }

  enum Action: ViewAction {
    case view(View)

    @CasePathable
    enum View: Equatable {
      case copyTapped
      case task
    }
  }

  @Dependency(\.appInfo) var appInfo
  @Dependency(\.pasteboard) var pasteboard

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .view(.copyTapped):
        guard let info = state.info else { return .none }
        state.didCopy = true
        return .run { [pasteboard] _ in
          await pasteboard.copy(info.summary)
        }

      case .view(.task):
        state.info = appInfo
        return .none
      }
    }
  }
}
