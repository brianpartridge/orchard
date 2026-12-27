import ComposableArchitecture
import DesignSystem
import SwiftUI

@ViewAction(for: SettingsFeature.self)
struct SettingsView: View {
  @Bindable var store: StoreOf<SettingsFeature>
  @Environment(\.scenePhase) private var scenePhase

  /// The name of Settings, for its title and for the toolbar button on Today.
  static var title: Text {
    Text(
      "Settings",
      bundle: .module,
      comment: "Quotes: the toolbar button on Today and the title of the Quotes settings."
    )
  }

  var body: some View {
    content
      .navigationTitle(Self.title)
      .task { await send(.task).finish() }
      .onChange(of: scenePhase) { _, phase in
        send(.scenePhaseChanged(phase))
      }
  }

  @ViewBuilder private var content: some View {
    if let settings = store.settings {
      Form {
        Section {
          Toggle(isOn: $store.isSwitchOn.sending(\.view.isOnChanged)) {
            Label {
              Text(
                "Morning quote",
                bundle: .module,
                comment: "Quotes: the switch in Settings that turns the morning notification on or off."
              )
            } icon: {
              Image(systemName: "bell")
            }
          }
          .disabled(store.isAskingPermission)
          if settings.isOn {
            DatePicker(
              selection: $store.pickerDate.sending(\.view.timeChanged),
              displayedComponents: .hourAndMinute
            ) {
              Text(
                "Time",
                bundle: .module,
                comment: "Quotes: the label of the time of the morning notification in Settings."
              )
            }
            // The picker date holds the time in UTC, so it is the same in every time zone.
            .environment(\.timeZone, .gmt)
          }
        } footer: {
          Text(
            "Orchard asks for permission to send notifications, so that a quote can arrive each morning.",
            bundle: .module,
            comment:
              "Quotes: the one sentence under the morning quote switch that says why Orchard asks for permission."
          )
        }

        if store.isPermissionDenied {
          Section {
            Label {
              Text(
                "Notifications are off for Orchard, so the morning quote cannot arrive. You can allow them in iOS Settings.",
                bundle: .module,
                comment: "Quotes: the note in Settings when the user said no to notifications."
              )
            } icon: {
              Image(systemName: "bell.slash")
            }
            Button {
              send(.openSystemSettingsButtonTapped)
            } label: {
              Text(
                "Open iOS Settings",
                bundle: .module,
                comment: "Quotes: the button in Settings that opens Orchard's notification settings in iOS."
              )
            }
          }
        }
      }
    } else {
      ProgressView()
    }
  }
}
