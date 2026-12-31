import ComposableArchitecture
import DesignSystem
import SwiftUI

/// The sheet that adds or renames a counter.
@ViewAction(for: EditFeature.self)
struct EditView: View {
  @Bindable var store: StoreOf<EditFeature>
  @FocusState private var isTitleFocused: Bool

  var body: some View {
    NavigationStack {
      Form {
        TextField(
          text: $store.title.sending(\.view.titleChanged),
          prompt: Text(
            "Coffee",
            bundle: .module,
            comment: "Counter: an example title in the empty title field."
          )
        ) {
          Text("Title", bundle: .module, comment: "Counter: the field for a counter's title.")
        }
        .focused($isTitleFocused)
        .submitLabel(.done)
        .onSubmit { send(.saveButtonTapped) }
      }
      .navigationTitle(
        store.counterID == nil
          ? Text(
            "New Counter",
            bundle: .module,
            comment: "Counter: the title of the sheet that adds a counter."
          )
          : Text(
            "Rename Counter",
            bundle: .module,
            comment: "Counter: the title of the sheet that renames a counter."
          )
      )
      .inlineTitle()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button {
            send(.cancelButtonTapped)
          } label: {
            Text(
              "Cancel",
              bundle: .module,
              comment: "Counter: closes the sheet or the alert, and changes nothing."
            )
          }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button {
            send(.saveButtonTapped)
          } label: {
            Text("Save", bundle: .module, comment: "Counter: saves the counter's title and closes the sheet.")
          }
          .disabled(!store.canSave)
        }
      }
      .onAppear { isTitleFocused = true }
    }
  }
}
