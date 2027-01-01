import ComposableArchitecture
import DesignSystem
import HomeKitClient
import SwiftUI

public struct RootView: View {
  @Bindable var store: StoreOf<RootFeature>

  public var body: some View {
    content
      .task { await store.send(.view(.task)).finish() }
  }

  @ViewBuilder private var content: some View {
    switch store.content {
    case .loading:
      NavigationStack {
        ProgressView {
          Text(
            "Loading…",
            bundle: .module,
            comment: "HomeKit Browser: shown while HomeKit has not given the homes yet."
          )
        }
      }
    case .noAccess:
      NavigationStack {
        EmptyState(
          Text(
            "No Access to Home Data",
            bundle: .module,
            comment: "HomeKit Browser: the title when Orchard may not read the Home data."
          ),
          systemImage: "lock.shield",
          message: Text(
            "Orchard needs access to your Home data to show your homes. You can allow it in Settings.",
            bundle: .module,
            comment:
              "HomeKit Browser: the message when Orchard may not read the Home data. Settings is the Settings app."
          )
        ) {
          Button {
            store.send(.view(.openSettingsButtonTapped))
          } label: {
            Text(
              "Open Settings",
              bundle: .module,
              comment: "HomeKit Browser: the button that opens Orchard's page in the Settings app."
            )
          }
        }
      }
    case .noHomes:
      NavigationStack {
        EmptyState(
          Text("No Homes", bundle: .module, comment: "HomeKit Browser: the title when HomeKit has no home."),
          systemImage: "house",
          message: Text(
            "Homes that you add in the Home app show here.",
            bundle: .module,
            comment: "HomeKit Browser: the message when HomeKit has no home."
          )
        )
      }
    case .browser(let home):
      // The content is the browser only while its state exists.
      if let browserStore = store.scope(\.browser, action: \.browser) {
        BrowserView(store: browserStore) {
          homeMenu(home)
        }
      }
    }
  }

  /// A menu of the homes, in HomeKit's order, with the chosen home's name.
  private func homeMenu(_ home: Home) -> some View {
    Menu {
      Picker(selection: $store.chosenHomeID.sending(\.view.homeChosen)) {
        ForEach(store.homes, id: \.id) { home in
          Text(home.name).tag(Optional(home.id))
        }
      } label: {
        Text(
          "Home",
          bundle: .module,
          comment:
            "HomeKit Browser: a home, as the name of the home menu and as the kind of a node in its details."
        )
      }
    } label: {
      Label(home.name, systemImage: "house")
    }
  }
}
