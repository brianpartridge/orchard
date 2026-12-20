import ComposableArchitecture
import SwiftUI

public struct RootView: View {
  @Bindable var store: StoreOf<RootFeature>

  public var body: some View {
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
