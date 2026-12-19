import ComposableArchitecture
import DesignSystem
import SwiftUI

@ViewAction(for: LauncherFeature.self)
struct LauncherView: View {
  let store: StoreOf<LauncherFeature>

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
        }
      }
      .navigationTitle(Text("Orchard", bundle: .module))
    }
    .task { await send(.task).finish() }
  }
}
