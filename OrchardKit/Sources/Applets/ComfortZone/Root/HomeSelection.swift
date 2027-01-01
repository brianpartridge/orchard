import Foundation
import HomeKitClient

/// The home that the user last chose, kept as `selection.v1` in the applet's
/// key-value store. It never syncs, because HomeKit ids differ on each device.
struct HomeSelection: Codable, Equatable, Sendable {
  /// The key in the applet's key-value store.
  static let key = "selection.v1"

  var homeID: UUID
}

extension HomeSelection {
  /// The home to show in `homes`.
  ///
  /// The home on screen stays while `homes` has it. Otherwise the last used
  /// home, when `homes` has it, then the primary home, then the first home.
  ///
  /// - Parameters:
  ///   - homes: The homes of the newest update, in HomeKit's order.
  ///   - current: The id of the home on screen, if one is.
  ///   - lastUsed: Reads the id in `selection.v1`. It is read only when the
  ///     home on screen is gone, so a value that does not decode moves aside
  ///     only then.
  /// - Returns: The id of the home to show, or `nil` when `homes` is empty.
  static func chosenHomeID(
    in homes: [Home],
    current: UUID?,
    lastUsed: () -> UUID?
  ) -> UUID? {
    if let current, homes.contains(where: { $0.id == current }) {
      return current
    }
    guard !homes.isEmpty else { return nil }
    if let lastUsed = lastUsed(), homes.contains(where: { $0.id == lastUsed }) {
      return lastUsed
    }
    return (homes.first(where: \.isPrimary) ?? homes.first)?.id
  }
}
