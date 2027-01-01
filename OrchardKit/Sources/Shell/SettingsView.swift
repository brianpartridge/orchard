import ComposableArchitecture
import DesignSystem
import SwiftUI

@ViewAction(for: SettingsFeature.self)
struct SettingsView: View {
  @Bindable var store: StoreOf<SettingsFeature>

  var body: some View {
    NavigationStack(path: $store.scope(\.path, action: \.path)) {
      List {
        NavigationLink(state: SettingsFeature.Path.State.data(DataFeature.State())) {
          Label {
            Text("Data", bundle: .module, comment: "The Settings page that lists each applet's data.")
          } icon: {
            Image(systemName: "externaldrive")
          }
        }
        NavigationLink(state: SettingsFeature.Path.State.about(AboutFeature.State())) {
          Label {
            Text(
              "About",
              bundle: .module,
              comment: "The Settings page with Orchard's version, build and commit."
            )
          } icon: {
            Image(systemName: "info.circle")
          }
        }
        if store.showsCloseTipRow {
          Section {
            Button {
              send(.showCloseTipAgainTapped)
            } label: {
              Label {
                Text(
                  "Show the Close Tip Again",
                  bundle: .module,
                  comment: "Settings: shows the tip about the swipe that closes an applet on the next opens."
                )
              } icon: {
                Image(systemName: store.hasResetCloseTip ? "checkmark" : "arrow.up.to.line")
              }
            }
          } footer: {
            if store.hasResetCloseTip {
              Text(
                "The tip shows the next time an applet opens.",
                bundle: .module,
                comment: "Settings: under Show the Close Tip Again, after it was tapped."
              )
            }
          }
        }
      }
      .groupedListStyle()
      .navigationTitle(Text("Settings", bundle: .module, comment: "The title of Orchard's Settings."))
      .inlineTitle()
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button {
            send(.doneButtonTapped)
          } label: {
            Text("Done", bundle: .module, comment: "The button that closes Settings or an applet's info.")
          }
        }
      }
    } destination: { store in
      switch store.case {
      case .about(let store):
        AboutView(store: store)
      case .data(let store):
        DataView(store: store)
      }
    }
  }
}
