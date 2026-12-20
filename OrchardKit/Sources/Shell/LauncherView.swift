import ComposableArchitecture
import DesignSystem
import SwiftUI

@ViewAction(for: LauncherFeature.self)
struct LauncherView: View {
  @Bindable var store: StoreOf<LauncherFeature>

  @ScaledMetric(relativeTo: .title) private var tileWidth: CGFloat = 96

  var body: some View {
    NavigationStack {
      Group {
        if store.applets.isEmpty {
          ContentUnavailableView {
            Label {
              Text("No applets yet", bundle: .module)
            } icon: {
              Image(systemName: "tree")
            }
          }
        } else {
          ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: Spacing.medium)]) {
              ForEach(store.tiles) { tile in
                AppletTile(
                  Text(tile.displayName),
                  symbol: tile.symbol,
                  tint: tile.tint,
                  badgeCount: store.state.badgeCount(for: tile.id)
                ) {
                  send(.tileTapped(tile.id))
                }
                .contextMenu {
                  Button {
                    send(.infoTapped(tile.id))
                  } label: {
                    Label {
                      Text("Info", bundle: .module, comment: "The sheet with an applet's info and data.")
                    } icon: {
                      Image(systemName: "info.circle")
                    }
                  }
                  if store.state.isPinned(tile.id) {
                    Button {
                      send(.unpinTapped(tile.id))
                    } label: {
                      Label {
                        Text("Unpin", bundle: .module, comment: "Menu item that unpins an applet's tile.")
                      } icon: {
                        Image(systemName: "pin.slash")
                      }
                    }
                  } else {
                    Button {
                      send(.pinTapped(tile.id))
                    } label: {
                      Label {
                        Text("Pin", bundle: .module, comment: "Menu item that pins an applet's tile first.")
                      } icon: {
                        Image(systemName: "pin")
                      }
                    }
                  }
                }
              }
            }
            .padding(Spacing.large)
          }
          .overlay {
            if store.hasNoMatches {
              ContentUnavailableView.search(text: store.searchText)
            }
          }
        }
      }
      .searchable(
        store.isSearchable,
        text: $store.searchText.sending(\.view.searchChanged)
      )
      .navigationTitle(Text("Orchard", bundle: .module))
      .toolbar {
        ToolbarItem(placement: .primaryToolbarItem) {
          Button {
            send(.settingsButtonTapped)
          } label: {
            Label {
              Text("Settings", bundle: .module, comment: "The title of Orchard's Settings.")
            } icon: {
              Image(systemName: "gearshape")
            }
          }
          .pointerHover()
          // The usual shortcut for an app's settings on the Mac.
          .keyboardShortcut(",", modifiers: .command)
        }
      }
    }
    .sheet(item: $store.scope(\.destination, action: \.destination)) { store in
      switch store.case {
      case .info(let store):
        AppletInfoView(store: store)
      case .settings(let store):
        SettingsView(store: store)
      }
    }
    .task { await send(.task).finish() }
  }
}

extension View {
  /// The launcher's search field, only when `isShown`.
  @ViewBuilder fileprivate func searchable(_ isShown: Bool, text: Binding<String>) -> some View {
    if isShown {
      searchable(
        text: text,
        prompt: Text("Search Applets", bundle: .module, comment: "The launcher's search field.")
      )
    } else {
      self
    }
  }
}
