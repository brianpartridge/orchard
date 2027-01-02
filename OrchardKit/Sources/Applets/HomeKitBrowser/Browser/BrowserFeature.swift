import ComposableArchitecture
import Foundation
import HomeKitClient

/// The tree of one home in a split view, with the live values of the
/// characteristics on screen, and the selected node.
@Reducer struct BrowserFeature {
  @ObservableState struct State: Equatable, Identifiable {
    /// The home of the tree. Change it with ``show(_:)``.
    var home: Home
    /// ``BrowserTree/items(for:)`` of ``home``, made again only when it changes.
    var items: [TreeItem]
    /// The newest value of each watched characteristic, by its id.
    var values: [UUID: CharacteristicValue] = [:]
    /// The id of the selected item, whose details show.
    var selection: TreeItem.ID?
    /// Whether the home is HomeKit's, and not a snapshot. Only a live home
    /// watches its values.
    var isLive: Bool
    /// The text in the search field, as the user typed it.
    var searchQuery = ""
    /// ``TreeSearch/results(in:matching:)`` of ``searchQuery``, made again
    /// when the query or the home changes.
    var searchResults: [TreeSearchResult] = []

    init(home: Home, isLive: Bool = true) {
      self.home = home
      self.items = BrowserTree.items(for: home)
      self.isLive = isLive
    }

    /// The home's id. When the root shows another home, `ifLet` sees a new
    /// identity and cancels the watches of the old one.
    var id: UUID { home.id }

    /// The home as an item, over ``items``.
    var homeItem: TreeItem { BrowserTree.homeItem(for: home, items: items) }

    /// Whether the search results show in place of the tree: the query has
    /// more than spaces.
    var isSearching: Bool { TreeSearch.isSearching(searchQuery) }

    /// The selected item, while it is in the tree. Search can select the home.
    var selectedItem: TreeItem? {
      selection.flatMap { BrowserTree.item(withID: $0, in: [homeItem]) }
    }

    /// The details of the selected item, or none.
    var detailSections: [DetailSection] {
      selectedItem.map { NodeDetails.sections(for: $0, in: home, values: values) } ?? []
    }

    /// The characteristics that the details watch: the selected
    /// characteristic, or each characteristic of the selected service. A
    /// snapshot watches none.
    var detailsWatchIDs: Set<UUID> {
      guard isLive, let item = selectedItem else { return [] }
      switch item.kind {
      case .characteristic: return [item.nodeID]
      case .service: return Set((item.children ?? []).map(\.nodeID))
      case .home, .room, .zone, .accessory: return []
      }
    }

    /// The value that a row shows under its name: for a characteristic, the
    /// newest value from a watch, else its stored value, else "—". Other rows
    /// show none.
    func valueText(of item: TreeItem) -> String? {
      guard item.kind == .characteristic else { return nil }
      return (values[item.nodeID] ?? item.value)?.text ?? "—"
    }

    /// Clears the selection and the search, as Return to Live shows the
    /// live tree. The caller stops the watch of the details.
    mutating func clearSelectionAndSearch() {
      selection = nil
      searchQuery = ""
      searchResults = []
    }

    /// Shows a new version of the home. The tree is made again, and the
    /// selection stays while its item exists.
    mutating func show(_ home: Home) {
      guard home != self.home else { return }
      self.home = home
      items = BrowserTree.items(for: home)
      searchResults = TreeSearch.results(in: homeItem, matching: searchQuery)
      if selectedItem == nil {
        selection = nil
      }
    }
  }

  enum Action: ViewAction {
    /// A new version of the home changed what the details watch: the
    /// selected item is gone, or the selected service has other
    /// characteristics.
    case detailsWatchChanged
    /// A watch gave a new value.
    case valueChanged(CharacteristicUpdate)
    case view(View)

    @CasePathable
    enum View {
      /// The row of the item came on screen.
      case rowAppeared(TreeItem.ID)
      /// The row of the item left the screen.
      case rowDisappeared(TreeItem.ID)
      /// The user changed the text in the search field.
      case searchQueryChanged(String)
      /// The user selected a row, or cleared the selection.
      case selectionChanged(TreeItem.ID?)
    }
  }

  enum CancelID: Hashable {
    /// The watch of the details. A new selection cancels it.
    case details
    /// The watch of a characteristic's row, by the item's id.
    case row(TreeItem.ID)
  }

  @Dependency(\.homeKit) var homeKit

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .detailsWatchChanged:
        return watchDetails(state)

      case .valueChanged(let update):
        state.values[update.id] = update.value
        return .none

      case .view(.rowAppeared(let id)):
        guard
          state.isLive,
          let item = BrowserTree.item(withID: id, in: state.items),
          item.kind == .characteristic
        else { return .none }
        return .run { [homeKit, characteristicID = item.nodeID] send in
          for await update in homeKit.watch([characteristicID]) {
            await send(.valueChanged(update))
          }
        }
        .cancellable(id: CancelID.row(id), cancelInFlight: true)

      case .view(.rowDisappeared(let id)):
        return .cancel(id: CancelID.row(id))

      case .view(.searchQueryChanged(let query)):
        state.searchQuery = query
        state.searchResults = TreeSearch.results(in: state.homeItem, matching: query)
        return .none

      case .view(.selectionChanged(let id)):
        state.selection = id
        return watchDetails(state)
      }
    }
  }

  /// Watches what the details of the selection show, in place of the watch
  /// of the details before, or stops that watch when there is nothing to watch.
  private func watchDetails(_ state: State) -> Effect<Action> {
    let ids = state.detailsWatchIDs
    guard !ids.isEmpty else { return .cancel(id: CancelID.details) }
    return .run { [homeKit] send in
      for await update in homeKit.watch(ids) {
        await send(.valueChanged(update))
      }
    }
    .cancellable(id: CancelID.details, cancelInFlight: true)
  }
}
