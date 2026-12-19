extension AppletManifest {
  /// The start of every background task identifier: the bundle id.
  public static let backgroundTaskPrefix = "net.brianpartridge.orchard"

  /// The background mode in `UIBackgroundModes` that a refresh task needs.
  public static let backgroundRefreshMode = "fetch"

  /// The names of the applet's background refresh tasks, in the order of its
  /// capabilities.
  public var backgroundTasks: [String] {
    capabilities.compactMap { capability in
      guard case .backgroundRefresh(let task) = capability else { return nil }
      return task
    }
  }

  /// The system identifier of the applet's task `task`:
  /// `net.brianpartridge.orchard.<id>.<task>`.
  public func backgroundTaskIdentifier(_ task: String) -> String {
    "\(Self.backgroundTaskPrefix).\(id.rawValue).\(task)"
  }

  /// The system identifier of each of the applet's background refresh tasks.
  public var backgroundTaskIdentifiers: [String] {
    backgroundTasks.map(backgroundTaskIdentifier)
  }

  /// Whether `task` can end an identifier: the same rule as an applet id, so
  /// that the identifier has exactly one reading.
  static func isValidTaskName(_ task: String) -> Bool {
    AppletID(rawValue: task) != nil
  }

  /// A way in which the app's `Info.plist` and the manifests disagree.
  public enum InfoPlistViolation: Hashable, Sendable {
    /// A manifest names this task, and the permitted task identifiers in
    /// `Info.plist` do not list it. The system would refuse to register it.
    case taskNotPermitted(String)
    /// The permitted task identifiers in `Info.plist` list this task, and no
    /// manifest names it. The system requires a handler for every listed task.
    case taskWithoutApplet(String)
    /// A capability needs this mode in `UIBackgroundModes`, and it is missing.
    case missingBackgroundMode(String)
  }

  /// Every way in which `Info.plist` and `manifests` disagree.
  ///
  /// - Parameters:
  ///   - permittedTaskIdentifiers: The permitted task identifiers in `Info.plist`.
  ///   - backgroundModes: `UIBackgroundModes`.
  public static func infoPlistViolations(
    in manifests: [AppletManifest],
    permittedTaskIdentifiers: [String],
    backgroundModes: [String]
  ) -> [InfoPlistViolation] {
    let named = manifests.flatMap(\.backgroundTaskIdentifiers)
    let permitted = Set(permittedTaskIdentifiers)
    let namedSet = Set(named)
    var violations: [InfoPlistViolation] = []
    for identifier in named where !permitted.contains(identifier) {
      violations.append(.taskNotPermitted(identifier))
    }
    for identifier in permittedTaskIdentifiers where !namedSet.contains(identifier) {
      violations.append(.taskWithoutApplet(identifier))
    }
    if !named.isEmpty, !backgroundModes.contains(backgroundRefreshMode) {
      violations.append(.missingBackgroundMode(backgroundRefreshMode))
    }
    return violations
  }
}
