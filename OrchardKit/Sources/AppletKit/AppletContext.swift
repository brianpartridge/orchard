import Dependencies
import DependenciesMacros

/// How an applet talks to the shell. The shell sets it in each applet's scope.
@DependencyClient
public struct AppletContext: Sendable {
  /// The id of the applet whose scope this is.
  public var id: @Sendable () -> AppletID = { "unimplemented" }
  /// Shows "Link not recognised", for a link whose route parsed but whose
  /// item the applet cannot find.
  public var reportUnrecognizedLink: @Sendable () -> Void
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
