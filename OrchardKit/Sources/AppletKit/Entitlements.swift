extension AppletManifest {
  /// The iCloud service in `com.apple.developer.icloud-services` that a sync
  /// needs.
  static let cloudKitService = "CloudKit"

  /// The background mode in `UIBackgroundModes` that CloudKit's silent pushes
  /// need.
  static let remoteNotificationMode = "remote-notification"

  /// A way in which the app's entitlements, or its `Info.plist`, lack what an
  /// applet's sync needs. CloudKit ends an app that uses a container that its
  /// entitlements do not list.
  public enum EntitlementsViolation: Hashable, Sendable {
    /// An applet syncs with this container, and
    /// `com.apple.developer.icloud-container-identifiers` does not list it.
    case containerNotEntitled(String)
    /// An applet syncs, and `com.apple.developer.icloud-services` lacks
    /// `CloudKit`.
    case missingCloudKit
    /// An applet syncs, and `aps-environment` is missing, so no silent push
    /// tells the app about changes in iCloud.
    case missingPush
    /// An applet syncs, and `UIBackgroundModes` lacks this mode.
    case missingBackgroundMode(String)
  }

  /// Everything that an applet in `manifests` needs to sync and that the
  /// entitlements or `Info.plist` lack. When no applet syncs, nothing is
  /// needed.
  ///
  /// - Parameters:
  ///   - iCloudServices: `com.apple.developer.icloud-services`.
  ///   - iCloudContainers: `com.apple.developer.icloud-container-identifiers`.
  ///   - pushEnvironment: `aps-environment`, or `nil` when it is missing.
  ///   - backgroundModes: `UIBackgroundModes` in `Info.plist`.
  public static func entitlementsViolations(
    in manifests: [AppletManifest],
    iCloudServices: [String],
    iCloudContainers: [String],
    pushEnvironment: String?,
    backgroundModes: [String]
  ) -> [EntitlementsViolation] {
    let synced = manifests.flatMap(\.cloudContainers)
    guard !synced.isEmpty else { return [] }
    let entitled = Set(iCloudContainers)
    var violations: [EntitlementsViolation] = []
    for container in synced where !entitled.contains(container) {
      violations.append(.containerNotEntitled(container))
    }
    if !iCloudServices.contains(cloudKitService) {
      violations.append(.missingCloudKit)
    }
    if pushEnvironment == nil {
      violations.append(.missingPush)
    }
    if !backgroundModes.contains(remoteNotificationMode) {
      violations.append(.missingBackgroundMode(remoteNotificationMode))
    }
    return violations
  }
}
