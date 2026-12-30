import Dependencies

#if os(iOS)
  import UIKit
#endif

/// The app's registration for remote notifications, so that CloudKit can send
/// its silent pushes.
///
/// It is SPI, so an applet cannot import it by accident. Only the shell
/// registers, once after launch. Registering needs no permission and shows
/// nothing.
@_spi(AppletHost) public struct RemoteNotifications: Sendable {
  /// Asks the system for a device token for remote notifications.
  public var register: @MainActor @Sendable () -> Void

  public init(register: @escaping @MainActor @Sendable () -> Void) {
    self.register = register
  }
}

extension RemoteNotifications: DependencyKey {
  /// `UIApplication` on iPhone, iPad and Mac Catalyst. macOS has none, so
  /// there it registers nothing.
  public static var liveValue: RemoteNotifications {
    #if os(iOS)
      RemoteNotifications {
        UIApplication.shared.registerForRemoteNotifications()
      }
    #else
      RemoteNotifications {}
    #endif
  }

  /// Reports an issue. A test that reaches the registration sets its own value.
  public static var testValue: RemoteNotifications {
    RemoteNotifications {
      reportIssue("Unimplemented: RemoteNotifications.register")
    }
  }
}

extension DependencyValues {
  @_spi(AppletHost) public var remoteNotifications: RemoteNotifications {
    get { self[RemoteNotifications.self] }
    set { self[RemoteNotifications.self] = newValue }
  }
}
