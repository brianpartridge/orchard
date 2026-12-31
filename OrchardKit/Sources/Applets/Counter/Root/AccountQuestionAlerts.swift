import ComposableArchitecture

/// The alerts after a change of the iCloud account.
extension AlertState where Action == RootFeature.Action.Alert {
  /// Asks whether to keep the counters on this device. Keep is the default.
  static func accountQuestion(_ question: CounterAccountQuestion) -> Self {
    AlertState {
      switch question.change {
      case .signOut:
        TextState(
          "You signed out of iCloud",
          bundle: .module,
          comment: "Counter: the title of the alert after the user signed out of iCloud."
        )
      case .switchAccounts:
        TextState(
          "The iCloud account changed",
          bundle: .module,
          comment: "Counter: the title of the alert after another iCloud account signed in."
        )
      }
    } actions: {
      ButtonState(role: .cancel, action: .keepTapped) {
        TextState(
          "Keep on This Device",
          bundle: .module,
          comment: "Counter: keeps the counters on this device after a change of the iCloud account."
        )
      }
      ButtonState(role: .destructive, action: .removeTapped) {
        TextState(
          "Remove from This Device…",
          bundle: .module,
          comment:
            "Counter: asks again before it removes the counters from this device after a change of the iCloud account."
        )
      }
    } message: {
      TextState(
        "Your counters are still on this device. The copy in iCloud does not change.",
        bundle: .module,
        comment: "Counter: the message of the alert after a change of the iCloud account."
      )
    }
  }

  /// Asks again before the counters go from this device.
  static var confirmRemoval: Self {
    AlertState {
      TextState(
        "Remove all counters from this device?",
        bundle: .module,
        comment:
          "Counter: the title of the alert that asks again before it removes the counters from this device."
      )
    } actions: {
      ButtonState(role: .destructive, action: .removeConfirmed) {
        TextState(
          "Remove",
          bundle: .module,
          comment: "Counter: removes every counter from this device, after a backup."
        )
      }
      ButtonState(role: .cancel, action: .keepTapped) {
        TextState(
          "Cancel",
          bundle: .module,
          comment: "Counter: closes the sheet or the alert, and changes nothing."
        )
      }
    } message: {
      TextState(
        "Counter keeps a backup in its data, which you can export in Settings, Data.",
        bundle: .module,
        comment:
          "Counter: the message of the alert that asks again before it removes the counters. Settings is Orchard's Settings screen."
      )
    }
  }

  /// Says that a removal left every counter on this device, because the
  /// backup or the delete failed.
  static var removalFailed: Self {
    AlertState {
      TextState(
        "Could not remove the counters",
        bundle: .module,
        comment: "Counter: the title of the alert when the counters could not be removed from this device."
      )
    } message: {
      TextState(
        "Nothing was removed. Your counters are still on this device.",
        bundle: .module,
        comment: "Counter: the message of the alert when the counters could not be removed from this device."
      )
    }
  }
}
