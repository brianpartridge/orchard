import ComposableArchitecture
import DesignSystem
import SwiftUI

public struct RootView: View {
  let store: StoreOf<RootFeature>

  public var body: some View {
    NavigationStack {
      Group {
        switch store.databaseStatus {
        case .open:
          EmptyState(
            Text("No counters yet", bundle: .module, comment: "Counter: the list when it has no counters."),
            systemImage: "plus.forwardslash.minus"
          )
        case .unavailable:
          EmptyState(
            Text(
              "Your counters are safe",
              bundle: .module,
              comment: "Counter: the title when Counter cannot open its data."
            ),
            systemImage: "lock.shield",
            message: Text(
              "Counter could not open its data, so it left the data unchanged. In Settings, Data, you can export it, or move the data aside and start empty.",
              bundle: .module,
              comment:
                "Counter: the message when Counter cannot open its data. Settings is Orchard's Settings screen."
            )
          )
        }
      }
      .navigationTitle(
        Text(
          "Counter",
          bundle: .module,
          comment: "The name of the Counter applet, on its tile, and the title of the list of counters."
        )
      )
    }
  }
}
