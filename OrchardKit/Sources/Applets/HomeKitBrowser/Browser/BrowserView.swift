import ComposableArchitecture
import DesignSystem
import SwiftUI

/// The tree of a home beside the details of the selected node. On an iPhone
/// the split view collapses, and the details open over the tree.
@ViewAction(for: BrowserFeature.self)
struct BrowserView<HomeMenu: View>: View {
  @Bindable var store: StoreOf<BrowserFeature>
  /// The control that chooses a home, at the leading end of the toolbar.
  let homeMenu: HomeMenu

  init(store: StoreOf<BrowserFeature>, @ViewBuilder homeMenu: () -> HomeMenu) {
    self.store = store
    self.homeMenu = homeMenu()
  }

  var body: some View {
    NavigationSplitView {
      tree
        .navigationTitle(store.home.name)
        .toolbar {
          ToolbarItem(placement: .navigation) {
            homeMenu
          }
        }
    } detail: {
      detail
    }
  }

  private var tree: some View {
    List(store.items, children: \.children, selection: $store.selection.sending(\.view.selectionChanged)) {
      item in
      TreeRow(item: item, value: store.state.valueText(of: item))
        .onAppear { send(.rowAppeared(item.id)) }
        .onDisappear { send(.rowDisappeared(item.id)) }
    }
    .overlay {
      if store.items.isEmpty {
        EmptyState(
          Text(
            "Empty",
            bundle: .module,
            comment: "HomeKit Browser: the title when the home has no room and no zone."
          ),
          systemImage: "square.dashed",
          message: Text(
            "Nothing to show.",
            bundle: .module,
            comment: "HomeKit Browser: the message when the home has no room and no zone."
          )
        )
      }
    }
  }

  @ViewBuilder private var detail: some View {
    if let item = store.selectedItem {
      DetailView(title: item.name, sections: store.state.detailSections)
    } else {
      EmptyState(
        Text(
          "Select a Node",
          bundle: .module,
          comment: "HomeKit Browser: the title of the details when no node is selected."
        ),
        systemImage: "waveform.path",
        message: Text(
          "Pick a room, accessory, service, or characteristic to inspect it.",
          bundle: .module,
          comment: "HomeKit Browser: the message of the details when no node is selected."
        )
      )
    }
  }
}

/// A row of the tree: the symbol of its kind, its name, and a
/// characteristic's value under it.
private struct TreeRow: View {
  let item: TreeItem
  let value: String?
  /// The width of the symbol, which grows with the text size.
  @ScaledMetric(relativeTo: .body) private var symbolWidth = 20.0

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: item.symbol)
        .foregroundStyle(.secondary)
        .frame(width: symbolWidth)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(item.name)
        if let value {
          Text(value)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      }
      Spacer(minLength: 0)
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityValue(item.kind.title)
  }
}

extension TreeItemKind {
  /// The name of the kind, as the details show it, and as the title of the
  /// section of its fields.
  var title: Text {
    switch self {
    case .home:
      Text(
        "Home",
        bundle: .module,
        comment:
          "HomeKit Browser: a home, as the name of the home menu, as the kind of a node in its details, and as a section of the details."
      )
    case .room:
      Text(
        "Room",
        bundle: .module,
        comment:
          "HomeKit Browser: the kind of a node that is a room, a section of its details, and a row of a zone's details and an accessory's details."
      )
    case .zone:
      Text(
        "Zone",
        bundle: .module,
        comment: "HomeKit Browser: the kind of a node that is a zone, and a section of its details."
      )
    case .accessory:
      Text(
        "Accessory",
        bundle: .module,
        comment: "HomeKit Browser: the kind of a node that is an accessory, and a section of its details."
      )
    case .service:
      Text(
        "Service",
        bundle: .module,
        comment: "HomeKit Browser: the kind of a node that is a service, and a section of its details."
      )
    case .characteristic:
      Text(
        "Characteristic",
        bundle: .module,
        comment: "HomeKit Browser: the kind of a node that is a characteristic, and a section of its details."
      )
    }
  }
}
