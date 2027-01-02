import ComposableArchitecture
import SwiftUI

/// "Save as Preset…", which asks for a name in an alert, then says "Saved"
/// for 2 seconds, as the old `SavePresetButton`.
@ViewAction(for: SavePresetFeature.self)
struct SavePresetButton: View {
  @Bindable var store: StoreOf<SavePresetFeature>
  /// The zone of the sheet, for the alert's message.
  let zoneName: String
  /// Whether the sheet's settings can be saved.
  let isEnabled: Bool

  var body: some View {
    Button {
      send(.buttonTapped)
    } label: {
      Label {
        if store.didSave {
          Text("Saved", bundle: .module, comment: "Comfort Zone: Save as Preset, for 2 seconds after a save.")
        } else {
          Text(
            "Save as Preset…",
            bundle: .module,
            comment: "Comfort Zone: in the climate and lights sheets, saves the settings under a name."
          )
        }
      } icon: {
        Image(systemName: store.didSave ? "checkmark" : "bookmark")
      }
      .frame(maxWidth: .infinity)
    }
    .buttonStyle(.bordered)
    .disabled(!isEnabled)
    .alert(
      Text(
        "Save Preset",
        bundle: .module,
        comment: "Comfort Zone: the title of the alert that names a preset."
      ),
      isPresented: $store.isNaming.sending(\.view.namingChanged)
    ) {
      TextField(text: $store.name.sending(\.view.nameChanged)) {
        Text("Name", bundle: .module, comment: "Comfort Zone: the field for the name of a preset.")
      }
      Button {
        send(.saveTapped)
      } label: {
        Text("Save", bundle: .module, comment: "Comfort Zone: saves the preset under the name in the alert.")
      }
      .disabled(!store.canSave)
      Button(role: .cancel) {
      } label: {
        Text(
          "Cancel",
          bundle: .module,
          comment:
            "Comfort Zone: closes the sheet that Configure opened, or the alert that names a preset, and changes nothing."
        )
      }
    } message: {
      Text(
        "Saves these settings as a preset that you can apply to \(zoneName) or any other zone.",
        bundle: .module,
        comment: "Comfort Zone: the message of the alert that names a preset. The value is the zone."
      )
    }
  }
}
