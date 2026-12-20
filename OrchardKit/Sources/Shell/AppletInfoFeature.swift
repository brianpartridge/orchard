import AppletKit
import ComposableArchitecture

/// The sheet that a long press on a tile opens with Info: Orchard's version,
/// the size of the applet's data, Export and Move Data Aside.
///
/// The data and its actions are ``DataFeature``, the reducer of Settings,
/// Data, kept to this one applet. So both places export and move aside in the
/// same way.
@Reducer struct AppletInfoFeature {
  @ObservableState struct State: Equatable {
    var tile: Tile
    /// Orchard's version, once the sheet has read it.
    var version: String?
    var data: DataFeature.State

    init(tile: Tile) {
      self.tile = tile
      data = DataFeature.State(applet: tile.id)
    }

    /// The applet's line of the data, once it has loaded.
    var row: DataRow? { data.rows[id: tile.id] }
  }

  enum Action: ViewAction {
    case data(DataFeature.Action)
    case view(View)

    @CasePathable
    enum View: Equatable {
      case doneButtonTapped
      case task
    }
  }

  @Dependency(\.appInfo) var appInfo
  @Dependency(\.dismiss) var dismiss

  var body: some Reducer<State, Action> {
    Scope(\.data, action: \.data) {
      DataFeature()
    }
    Reduce { state, action in
      switch action {
      case .data:
        return .none

      case .view(.doneButtonTapped):
        return .run { [dismiss] _ in await dismiss() }

      case .view(.task):
        state.version = appInfo.version
        return .send(.data(.view(.task)))
      }
    }
  }
}
