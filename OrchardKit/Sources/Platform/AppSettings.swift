import Dependencies
import Foundation

#if os(iOS)
  import UIKit
#endif

/// Opens Orchard's page in the Settings app, where the user allows what Orchard
/// may use, such as Home data.
///
/// It is SPI, so an applet cannot import it by accident. An applet asks the
/// shell through `AppletContext.openAppSettings()` instead.
@_spi(AppletHost) public struct AppSettings: Sendable {
  /// Opens Orchard's page in the Settings app.
  public var open: @MainActor @Sendable () async -> Void

  public init(open: @escaping @MainActor @Sendable () async -> Void) {
    self.open = open
  }
}

extension AppSettings: DependencyKey {
  /// Opens `UIApplication.openSettingsURLString`.
  public static var liveValue: AppSettings {
    AppSettings(
      open: {
        #if os(iOS)
          guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
          await UIApplication.shared.open(url)
        #endif
      }
    )
  }

  /// Reports an issue. A test that opens Orchard's settings sets its own value.
  public static var testValue: AppSettings {
    AppSettings(open: { reportIssue("Unimplemented: AppSettings.open") })
  }
}

extension DependencyValues {
  @_spi(AppletHost) public var appSettings: AppSettings {
    get { self[AppSettings.self] }
    set { self[AppSettings.self] = newValue }
  }
}
