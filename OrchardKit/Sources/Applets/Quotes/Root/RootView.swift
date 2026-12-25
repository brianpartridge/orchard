import ComposableArchitecture
import DesignSystem
import SwiftUI

public struct RootView: View {
  @Bindable var store: StoreOf<RootFeature>
  @Environment(\.scenePhase) private var scenePhase

  public var body: some View {
    content
      .task { await store.send(.view(.task)).finish() }
      .onChange(of: scenePhase) { _, phase in
        store.send(.view(.scenePhaseChanged(phase)))
      }
  }

  @ViewBuilder private var content: some View {
    switch store.databaseStatus {
    case .open:
      tabs
    case .unavailable:
      NavigationStack {
        EmptyState(
          Text(
            "Your quotes are safe",
            bundle: .module,
            comment: "Quotes: the title when Quotes cannot open its data."
          ),
          systemImage: "lock.shield",
          message: Text(
            "Quotes could not open its data, so it left the data unchanged. In Settings, Data, you can export it, or move the data aside and start empty.",
            bundle: .module,
            comment:
              "Quotes: the message when Quotes cannot open its data. Settings is Orchard's Settings screen."
          )
        )
        .navigationTitle(
          Text("Quotes", bundle: .module, comment: "The name of the Quotes applet, on its tile.")
        )
      }
    }
  }

  private var tabs: some View {
    TabView(selection: $store.tab.sending(\.view.tabSelected)) {
      Tab(value: .today) {
        NavigationStack {
          Color.clear.navigationTitle(today)
        }
      } label: {
        today
      }

      Tab(value: .history) {
        NavigationStack {
          Color.clear.navigationTitle(history)
        }
      } label: {
        history
      }

      Tab(value: .settings) {
        NavigationStack {
          Color.clear.navigationTitle(settings)
        }
      } label: {
        settings
      }
    }
  }

  private var today: Text {
    Text("Today", bundle: .module, comment: "Quotes: the tab and the title of the quote of the day.")
  }

  private var history: Text {
    Text("History", bundle: .module, comment: "Quotes: the tab and the title of the list of past quotes.")
  }

  private var settings: Text {
    Text("Settings", bundle: .module, comment: "Quotes: the tab and the title of the Quotes settings.")
  }
}
