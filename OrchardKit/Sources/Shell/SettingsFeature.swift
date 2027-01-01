import ComposableArchitecture
import Platform
import os

/// Orchard's Settings: a list of pages, each pushed on a stack.
@Reducer struct SettingsFeature {
  @ObservableState struct State: Equatable {
    var path = StackState<Path.State>()
    /// Whether the row that shows the close tip again is there. The Mac has
    /// no swipe and no tip.
    var showsCloseTipRow = true
    /// Whether the row was tapped, so the tip shows on the next opens.
    var hasResetCloseTip = false
  }

  enum Action: ViewAction {
    case path(StackActionOf<Path>)
    case view(View)

    @CasePathable
    enum View: Equatable {
      case doneButtonTapped
      case showCloseTipAgainTapped
    }
  }

  @Reducer enum Path {
    case about(AboutFeature)
    case data(DataFeature)
  }

  @Dependency(\.dismiss) var dismiss
  @Dependency(\.appletLogger) var logger
  /// The shell's own suite, not an applet's.
  @Dependency(\.keyValueStore) var shellSettings

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .path:
        return .none

      case .view(.doneButtonTapped):
        return .run { [dismiss] _ in await dismiss() }

      case .view(.showCloseTipAgainTapped):
        // The count starts from zero, also after a close with the swipe.
        CloseTipProgress().save(to: shellSettings, logger: logger)
        state.hasResetCloseTip = true
        return .none
      }
    }
    .forEach(\.path, action: \.path)
  }
}

extension SettingsFeature.Path.State: Equatable {}
