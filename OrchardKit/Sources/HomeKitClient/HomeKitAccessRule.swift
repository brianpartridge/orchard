import Foundation

/// What the live backend sends for HomeKit's authorization status.
enum HomeKitAccessRule {
  /// The update to send, or `nil` to send nothing yet.
  ///
  /// - Parameters:
  ///   - isDetermined: The status has `.determined`. Until then the system
  ///     asks the user, and the applet stays on Loading.
  ///   - isRestricted: The status has `.restricted`. It comes first.
  ///   - isAuthorized: The status has `.authorized`.
  ///   - homes: The homes, or `nil` until HomeKit first gave them.
  static func update(
    isDetermined: Bool,
    isRestricted: Bool,
    isAuthorized: Bool,
    homes: [Home]?
  ) -> HomesUpdate? {
    if isRestricted {
      return HomesUpdate(access: .restricted, homes: [])
    }
    guard isDetermined else { return nil }
    guard isAuthorized else {
      return HomesUpdate(access: .denied, homes: [])
    }
    return homes.map { HomesUpdate(access: .authorized, homes: $0) }
  }
}
