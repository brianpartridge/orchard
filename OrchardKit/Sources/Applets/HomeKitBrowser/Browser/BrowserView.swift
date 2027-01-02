import ComposableArchitecture
import DesignSystem
import SwiftUI

/// The tree of a home beside the details of the selected node. On an iPhone
/// the split view collapses, and the details open over the tree.
@ViewAction(for: BrowserFeature.self)
struct BrowserView<HomeMenu: View, SnapshotMenu: View, Banner: View>: View {
  @Bindable var store: StoreOf<BrowserFeature>
  /// The control that chooses a home, at the leading end of the toolbar.
  let homeMenu: HomeMenu
  /// The Snapshot menu, at the primary place of the toolbar.
  let snapshotMenu: SnapshotMenu
  /// The banner over the tree of a snapshot. A live home has none.
  let banner: Banner

  init(
    store: StoreOf<BrowserFeature>,
    @ViewBuilder homeMenu: () -> HomeMenu,
    @ViewBuilder snapshotMenu: () -> SnapshotMenu,
    @ViewBuilder banner: () -> Banner
  ) {
    self.store = store
    self.homeMenu = homeMenu()
    self.snapshotMenu = snapshotMenu()
    self.banner = banner()
  }

  var body: some View {
    NavigationSplitView {
      VStack(spacing: 0) {
        banner
        treeColumn
      }
      .searchable(
        text: $store.searchQuery.sending(\.view.searchQueryChanged),
        prompt: Text(
          "Search",
          bundle: .module,
          comment: "HomeKit Browser: the prompt of the field that searches the tree by name."
        )
      )
      .navigationTitle(store.home.name)
      .toolbar {
        ToolbarItem(placement: .navigation) {
          homeMenu
        }
        ToolbarItem(placement: .primaryAction) {
          snapshotMenu
        }
      }
    } detail: {
      detail
    }
  }

  /// The tree, or the search results while the query has more than spaces.
  @ViewBuilder private var treeColumn: some View {
    if store.isSearching {
      searchResults
    } else {
      tree
    }
  }

  private var searchResults: some View {
    List(store.searchResults, selection: $store.selection.sending(\.view.selectionChanged)) { result in
      SearchResultRow(result: result)
    }
    .overlay {
      if store.searchResults.isEmpty {
        ContentUnavailableView.search(text: store.searchQuery)
      }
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

/// A search result: the symbol of its kind, its name, and the names of its
/// parents under it.
private struct SearchResultRow: View {
  let result: TreeSearchResult
  /// The width of the symbol, which grows with the text size.
  @ScaledMetric(relativeTo: .body) private var symbolWidth = 20.0

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: result.kind.symbol)
        .foregroundStyle(.secondary)
        .frame(width: symbolWidth)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(result.name)
        if !result.path.isEmpty {
          Text(result.path)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
      }
      Spacer(minLength: 0)
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityValue(result.kind.title)
  }
}
