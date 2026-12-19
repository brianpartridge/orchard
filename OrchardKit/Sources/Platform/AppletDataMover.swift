import AppletKit
import Dependencies
import Foundation

/// Moves all of one applet's data aside, so that the applet starts empty.
///
/// The sandbox directory moves to a new quarantine entry, and the values of
/// the applet's key-value suite go with it, in `settings.plist`. Nothing is
/// deleted. Settings does this when Brian asks, after the shell has reset the
/// applet, so that nothing of it writes during the move.
///
/// It needs no applet, so the data of an applet that is not in this build
/// moves too. It is SPI, so that no applet can move another applet's data.
@_spi(AppletHost) public struct AppletDataMover: Sendable {
  @Dependency(\.storageRoots) private var roots
  @Dependency(\.userDefaultsSuites) private var suites
  @Dependency(\.systemNotificationCenter) private var center

  /// Reads the roots, the suites and the notification center from the
  /// dependencies of the caller. A move reads the date and ids from the
  /// dependencies where it runs, as ``Quarantine`` does.
  public init() {}

  /// Moves the sandbox directory and the key-value suite of the applet `id`
  /// to a new quarantine entry.
  ///
  /// The suite's values are copied into the entry before the sandbox moves,
  /// and removed from the suite only after the move. They are removed
  /// through the suite object that the applet's scope uses, so its
  /// `@Shared(.appStorage)` values see the change.
  ///
  /// - Returns: The new entry.
  /// - Throws: ``QuarantineError/nothingToMove`` when the applet has no
  ///   sandbox, ``AppletSandboxError/linked`` when the sandbox or the `Applets`
  ///   folder is a symbolic link, ``QuarantineError/linked`` when the
  ///   quarantine folders are, or the error of the move. When it throws,
  ///   the sandbox and the suite are as they were.
  public func moveAside(_ id: AppletID, reason: String) throws -> URL {
    let paths = AppletPaths(id: id, roots: roots)
    guard !paths.sandboxIsALink else { throw AppletSandboxError.linked }
    let settings = suites.storedValues(for: id)
    let entry = try Quarantine(paths: paths).moveSandbox(reason: reason, settings: settings)
    let defaults = suites.defaults(for: id)
    for key in settings.keys {
      defaults.removeObject(forKey: key)
    }
    return entry
  }

  /// Removes every pending and delivered notification of the applet `id`,
  /// and no other, as the applet's own `cancelAll()` does.
  public func cancelNotifications(of id: AppletID) async {
    // A client with a budget of 0 can still cancel. `cancelAll()` throws
    // only outside a scope, and this client has one.
    let client = NotificationClient.live(id: id, budget: 0, center: center, turn: NotificationTurn())
    try? await client.cancelAll()
  }
}
