import ComposableArchitecture
import DesignSystem
import HomeKitClient
import SwiftUI

public struct RootView: View {
  @Bindable var store: StoreOf<RootFeature>

  public var body: some View {
    NavigationStack {
      content
        .navigationTitle(
          Text(
            "Comfort Zone",
            bundle: .module,
            comment: "The name of the Comfort Zone applet, on its tile and as the title of its root screen."
          )
        )
    }
    .task { await store.send(.view(.task)).finish() }
  }

  @ViewBuilder private var content: some View {
    switch store.content {
    case .loading:
      ProgressView {
        Text(
          "Loading…",
          bundle: .module,
          comment: "Comfort Zone: shown while HomeKit has not given the homes yet."
        )
      }
    case .noAccess:
      EmptyState(
        Text(
          "No Access to Home Data",
          bundle: .module,
          comment: "Comfort Zone: the title when Orchard may not read the Home data."
        ),
        systemImage: "lock.shield",
        message: Text(
          "Comfort Zone needs access to your Home data to show your zones. You can allow it in Settings.",
          bundle: .module,
          comment:
            "Comfort Zone: the message when Orchard may not read the Home data. Settings is the Settings app."
        )
      ) {
        Button {
          store.send(.view(.openSettingsButtonTapped))
        } label: {
          Text(
            "Open Settings",
            bundle: .module,
            comment: "Comfort Zone: the button that opens Orchard's page in the Settings app."
          )
        }
      }
    case .noHomes:
      EmptyState(
        Text("No Homes", bundle: .module, comment: "Comfort Zone: the title when HomeKit has no home."),
        systemImage: "house",
        message: Text(
          "Homes that you add in the Home app show here.",
          bundle: .module,
          comment: "Comfort Zone: the message when HomeKit has no home."
        )
      )
    case .dashboard(let home):
      dashboard(home)
        .toolbar {
          ToolbarItem(placement: .navigation) {
            homeMenu(home)
          }
        }
    }
  }

  /// The chosen home's name and its number of zones, until the dashboard of #258.
  private func dashboard(_ home: Home) -> some View {
    VStack(spacing: 8) {
      Text(home.name)
        .font(.title2)
      Text(
        "\(home.zones.count) zones",
        bundle: .module,
        comment: "Comfort Zone: the number of zones in the chosen home."
      )
      .foregroundStyle(.secondary)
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
        Text("Home", bundle: .module, comment: "Comfort Zone: the name of the home menu.")
      }
    } label: {
      Label(home.name, systemImage: "house")
    }
  }
}
