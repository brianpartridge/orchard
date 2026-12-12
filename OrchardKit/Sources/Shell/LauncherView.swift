import ComposableArchitecture
import SwiftUI

struct LauncherView: View {
  let store: StoreOf<LauncherFeature>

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
        }
      }
      .navigationTitle(Text("Orchard", bundle: .module))
    }
  }
}
