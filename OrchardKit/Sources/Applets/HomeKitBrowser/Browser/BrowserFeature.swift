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

    init(home: Home, isLive: Bool = true) {
      self.home = home
      self.items = BrowserTree.items(for: home)
      self.isLive = isLive
    }

    /// The home's id. When the root shows another home, `ifLet` sees a new
    /// identity and cancels the watches of the old one.
    var id: UUID { home.id }

    /// The selected item, while it is in the tree.
    var selectedItem: TreeItem? {
      selection.flatMap { BrowserTree.item(withID: $0, in: items) }
    }

    /// The value that a row shows under its name: for a characteristic, the
    /// newest value from a watch, else its stored value, else "—". Other rows
    /// show none.
    func valueText(of item: TreeItem) -> String? {
      guard item.kind == .characteristic else { return nil }
      return (values[item.nodeID] ?? item.value)?.text ?? "—"
    }

    /// Shows a new version of the home. The tree is made again, and the
    /// selection stays while its item exists.
    mutating func show(_ home: Home) {
      guard home != self.home else { return }
      self.home = home
      items = BrowserTree.items(for: home)
      if selectedItem == nil {
        selection = nil
      }
    }
  }

  enum Action: ViewAction {
    /// A watch gave a new value.
    case valueChanged(CharacteristicUpdate)
    case view(View)

    @CasePathable
    enum View {
      /// The row of the item came on screen.
      case rowAppeared(TreeItem.ID)
      /// The row of the item left the screen.
      case rowDisappeared(TreeItem.ID)
      /// The user selected a row, or cleared the selection.
      case selectionChanged(TreeItem.ID?)
    }
  }

  enum CancelID: Hashable {
    /// The watch of a characteristic's row, by the item's id.
    case row(TreeItem.ID)
  }

  @Dependency(\.homeKit) var homeKit

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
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

      case .view(.selectionChanged(let id)):
        state.selection = id
        return .none
      }
    }
  }
}
