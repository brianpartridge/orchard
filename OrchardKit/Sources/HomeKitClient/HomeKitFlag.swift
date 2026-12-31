import Foundation

/// Whether the build has HomeKit. The app's `Info.plist` says so with
/// `OrchardHomeKit` = `YES`. The local Mac build, which may not have the
/// HomeKit entitlement, says `NO`, so no code there makes a home manager.
enum HomeKitFlag {
  /// The key in `Info.plist`.
  static let key = "OrchardHomeKit"

  /// Whether `infoDictionary` turns HomeKit on. Only `YES` does.
  static func isOn(in infoDictionary: [String: Any]?) -> Bool {
    (infoDictionary?[key] as? String) == "YES"
  }
}
