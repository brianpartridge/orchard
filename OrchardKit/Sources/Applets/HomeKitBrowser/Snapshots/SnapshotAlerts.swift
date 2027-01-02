import ComposableArchitecture
import Foundation

/// The alerts of a snapshot that does not open or does not save. Each one
/// gives a fixed reason, not the system's text, which can name a path.
extension AlertState where Action == RootFeature.Action.Alert {
  /// A picked file did not open. The view on screen stays.
  static func couldNotOpen(_ error: SnapshotError) -> Self {
    AlertState {
      TextState(
        "Could Not Open the Snapshot",
        bundle: .module,
        comment: "HomeKit Browser: the title of the alert when a picked snapshot file does not open."
      )
    } actions: {
      ButtonState.ok
    } message: {
      TextState(String(localized: error.reason))
    }
  }

  /// The save sheet could not save the snapshot, or it could not be made.
  static var couldNotExport: Self {
    AlertState {
      TextState(
        "Could Not Export the Snapshot",
        bundle: .module,
        comment: "HomeKit Browser: the title of the alert when a snapshot could not be saved."
      )
    } actions: {
      ButtonState.ok
    } message: {
      TextState(
        "The file could not be saved.",
        bundle: .module,
        comment: "HomeKit Browser: the reason that a snapshot could not be saved."
      )
    }
  }
}

extension ButtonState where Action == RootFeature.Action.Alert {
  /// OK, which only closes the alert.
  fileprivate static var ok: Self {
    ButtonState(role: .cancel) {
      TextState("OK", bundle: .module, comment: "HomeKit Browser: closes an alert about a snapshot.")
    }
  }
}
