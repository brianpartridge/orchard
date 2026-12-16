import AppletKit
import Dependencies
import os

extension Logger {
  /// The logger of the applet `id`: the bundle id as subsystem, the applet id
  /// as category. Only the shell makes it, in the applet's dependency scope.
  static func applet(_ id: AppletID) -> Logger {
    Logger(subsystem: StorageNames.bundleID, category: id.rawValue)
  }
}

private enum AppletLoggerKey: DependencyKey {
  /// The shell sets the applet's logger in each applet's scope. Outside one,
  /// messages go to the `unscoped` category.
  static var liveValue: Logger { Logger(subsystem: StorageNames.bundleID, category: "unscoped") }
  static var testValue: Logger { Logger(.disabled) }
}

extension DependencyValues {
  public var appletLogger: Logger {
    get { self[AppletLoggerKey.self] }
    set { self[AppletLoggerKey.self] = newValue }
  }
}
