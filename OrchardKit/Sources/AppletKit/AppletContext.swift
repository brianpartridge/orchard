import Dependencies
import DependenciesMacros

/// How an applet talks to the shell. The shell sets it in each applet's scope.
@DependencyClient
public struct AppletContext: Sendable {
  /// The id of the applet whose scope this is.
  public var id: @Sendable () -> AppletID = { "unimplemented" }
  /// Shows "Link not recognized", for a link whose route parsed but whose
  /// item the applet cannot find.
  public var reportUnrecognizedLink: @Sendable () -> Void
  /// Asks the user for permission to show notifications. Call it only when the
  /// user turns on something that needs them, never at launch. The system
  /// prompts only once, so a later call gives the earlier answer.
  ///
  /// - Returns: Whether Orchard may show notifications.
  public var requestNotificationPermission: @Sendable () async -> Bool = { false }
  /// Opens Orchard's notification settings, for a user who said no.
  public var openSystemSettings: @Sendable () async -> Void
  /// Opens Orchard's page in the Settings app, where the user allows what
  /// Orchard may use, such as Home data.
  public var openAppSettings: @Sendable () async -> Void
  /// Sets the applet's own badge count. Its tile shows it, and the app icon
  /// shows the sum of every applet's count. Zero or less shows none. The
  /// count stays until the applet sets another.
  public var setBadgeCount: @Sendable (_ count: Int) -> Void
  /// Sets the applet's newest sync status, from any isolation. Settings, Data
  /// shows it. The shell saves every status except `syncing`, so an applet
  /// that is not open shows the last status that it settled on.
  public var setSyncStatus: @Sendable (_ status: AppletSyncStatus) -> Void
}

extension AppletContext: TestDependencyKey {
  public static let testValue = AppletContext()
}

extension DependencyValues {
  public var appletContext: AppletContext {
    get { self[AppletContext.self] }
    set { self[AppletContext.self] = newValue }
  }
}
