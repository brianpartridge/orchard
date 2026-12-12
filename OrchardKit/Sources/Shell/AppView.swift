import ComposableArchitecture
import SwiftUI

struct AppView: View {
  let store: StoreOf<AppFeature>

  var body: some View {
    LauncherView(store: store.scope(\.launcher, action: \.launcher))
  }
}
