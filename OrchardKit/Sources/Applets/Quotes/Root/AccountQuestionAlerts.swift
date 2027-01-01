import ComposableArchitecture

/// The alerts after a change of the iCloud account.
extension AlertState where Action == RootFeature.Action.Alert {
  /// Asks whether to keep the favorites on this device. Keep is the default.
  static func accountQuestion(_ question: QuotesAccountQuestion) -> Self {
    AlertState {
      switch question.change {
      case .signOut:
        TextState(
          "You signed out of iCloud",
          bundle: .module,
          comment: "Quotes: the title of the alert after the user signed out of iCloud."
        )
      case .switchAccounts:
        TextState(
          "The iCloud account changed",
          bundle: .module,
          comment: "Quotes: the title of the alert after another iCloud account signed in."
        )
      }
    } actions: {
      ButtonState(role: .cancel, action: .keepTapped) {
        TextState(
          "Keep on This Device",
          bundle: .module,
          comment: "Quotes: keeps the favorites on this device after a change of the iCloud account."
        )
      }
      ButtonState(role: .destructive, action: .removeTapped) {
        TextState(
          "Remove from This Device…",
          bundle: .module,
          comment:
            "Quotes: asks again before it removes the favorites from this device after a change of the iCloud account."
        )
      }
    } message: {
      TextState(
        "Your favorites are still on this device. The copy in iCloud does not change.",
        bundle: .module,
        comment: "Quotes: the message of the alert after a change of the iCloud account."
      )
    }
  }

  /// Asks again before the favorites go from this device.
  static var confirmRemoval: Self {
    AlertState {
      TextState(
        "Remove all favorites from this device?",
        bundle: .module,
        comment:
          "Quotes: the title of the alert that asks again before it removes the favorites from this device."
      )
    } actions: {
      ButtonState(role: .destructive, action: .removeConfirmed) {
        TextState(
          "Remove",
          bundle: .module,
          comment: "Quotes: removes every favorite from this device, after a backup."
        )
      }
      ButtonState(role: .cancel, action: .keepTapped) {
        TextState(
          "Cancel",
          bundle: .module,
          comment: "Quotes: closes the alert, keeps the favorites on this device, and changes nothing."
        )
      }
    } message: {
      TextState(
        "Your favorites go from this device. The quotes of past days stay. Quotes keeps a backup in its data, which you can export in Settings, Data.",
        bundle: .module,
        comment:
          "Quotes: the message of the alert that asks again before it removes the favorites. Settings is Orchard's Settings screen."
      )
    }
  }

  /// Says that a removal left every favorite on this device, because the
  /// backup or the delete failed.
  static var removalFailed: Self {
    AlertState {
      TextState(
        "Could not remove the favorites",
        bundle: .module,
        comment: "Quotes: the title of the alert when the favorites could not be removed from this device."
      )
    } message: {
      TextState(
        "Nothing was removed. Your favorites are still on this device.",
        bundle: .module,
        comment: "Quotes: the message of the alert when the favorites could not be removed from this device."
      )
    }
  }
}
