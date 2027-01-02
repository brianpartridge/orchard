import ComposableArchitecture

extension AlertState where Action == RootFeature.Action.Alert {
  /// Names the accessories with a write that failed. `names` is their list,
  /// such as "Kitchen - Pantry Light and Lounge - Heat Pump".
  static func accessoriesDidNotChange(names: String) -> Self {
    AlertState {
      TextState(
        "Some Accessories Did Not Change",
        bundle: .module,
        comment: "Comfort Zone: the title of the alert after an accessory did not take a new setting."
      )
    } actions: {
      ButtonState(role: .cancel) {
        TextState(
          "OK",
          bundle: .module,
          comment: "Comfort Zone: closes the alert about accessories that did not change."
        )
      }
    } message: {
      TextState(
        "These did not answer: \(names).",
        bundle: .module,
        comment:
          "Comfort Zone: the message of the alert after an accessory did not take a new setting. The value is the list of the accessories."
      )
    }
  }
}
