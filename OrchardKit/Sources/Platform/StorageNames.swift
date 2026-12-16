import AppletKit

/// The names of the stores that belong to an applet outside its directory.
public enum StorageNames {
  /// Orchard's bundle id. It is a constant, so a build with another bundle id,
  /// such as the Mac smoke build, uses the same names inside its own container.
  public static let bundleID = "net.brianpartridge.orchard"

  /// `net.brianpartridge.orchard.applet.<id>`: the applet's key-value suite and
  /// keychain service.
  public static func applet(_ id: AppletID) -> String {
    "\(bundleID).applet.\(id.rawValue)"
  }

  /// The name that a value moved aside from `key` gets: `__quarantine.<key>.<timestamp>`.
  static func quarantine(_ key: String, movedAt: String) -> String {
    "__quarantine.\(key).\(movedAt)"
  }
}
