import Dependencies
import Foundation
import UserNotifications

#if os(iOS)
  import UIKit
#endif

/// A tap on one of Orchard's notifications.
@_spi(AppletHost) public struct NotificationTap: Equatable, Sendable {
  /// The notification's `userInfo["orchard.link"]`, or `nil` when it has none
  /// or the value is not a URL.
  public var link: URL?

  public init(link: URL?) {
    self.link = link
  }
}

/// The notification calls that are app-wide, so only the shell makes them: the
/// delegate, the permission prompt, the app badge and the system settings.
///
/// It is SPI, so an applet cannot import it by accident. An applet asks the
/// shell through `AppletContext` instead.
@_spi(AppletHost) public struct ShellNotifications: Sendable {
  /// Makes Orchard the notification center's delegate. The app must call it
  /// before launch ends, or the system gives a cold-start tap to nobody.
  public var becomeDelegate: @MainActor @Sendable () -> Void
  /// The taps on Orchard's notifications, from launch. A tap waits in the
  /// stream until someone reads it, so a cold-start tap is not lost. It is one
  /// stream for the process, so it has one reader: the shell's store.
  public var taps: @Sendable () -> AsyncStream<NotificationTap>
  /// Asks for permission to show alerts, play sounds and badge the app icon.
  /// The system shows its prompt only the first time.
  ///
  /// - Returns: Whether Orchard may show notifications.
  public var requestAuthorization: @Sendable () async throws -> Bool
  /// Sets the number on the app icon. Zero removes it.
  public var setBadgeCount: @Sendable (_ count: Int) async throws -> Void
  /// Opens Orchard's notification settings in the Settings app.
  public var openSettings: @MainActor @Sendable () async -> Void

  public init(
    becomeDelegate: @escaping @MainActor @Sendable () -> Void,
    taps: @escaping @Sendable () -> AsyncStream<NotificationTap>,
    requestAuthorization: @escaping @Sendable () async throws -> Bool,
    setBadgeCount: @escaping @Sendable (_ count: Int) async throws -> Void,
    openSettings: @escaping @MainActor @Sendable () async -> Void
  ) {
    self.becomeDelegate = becomeDelegate
    self.taps = taps
    self.requestAuthorization = requestAuthorization
    self.setBadgeCount = setBadgeCount
    self.openSettings = openSettings
  }
}

extension ShellNotifications: DependencyKey {
  /// The notification center of this app.
  public static var liveValue: ShellNotifications {
    ShellNotifications(
      becomeDelegate: {
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
      },
      taps: { NotificationDelegate.shared.taps },
      requestAuthorization: {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
      },
      setBadgeCount: { count in
        try await UNUserNotificationCenter.current().setBadgeCount(count)
      },
      openSettings: {
        #if os(iOS)
          guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
          await UIApplication.shared.open(url)
        #endif
      }
    )
  }

  /// Every call reports an issue. A test that reaches the shell's
  /// notifications sets its own value.
  public static var testValue: ShellNotifications {
    ShellNotifications(
      becomeDelegate: { reportIssue("Unimplemented: ShellNotifications.becomeDelegate") },
      taps: {
        reportIssue("Unimplemented: ShellNotifications.taps")
        return AsyncStream { $0.finish() }
      },
      requestAuthorization: {
        reportIssue("Unimplemented: ShellNotifications.requestAuthorization")
        return false
      },
      setBadgeCount: { _ in reportIssue("Unimplemented: ShellNotifications.setBadgeCount") },
      openSettings: { reportIssue("Unimplemented: ShellNotifications.openSettings") }
    )
  }
}

extension DependencyValues {
  @_spi(AppletHost) public var shellNotifications: ShellNotifications {
    get { self[ShellNotifications.self] }
    set { self[ShellNotifications.self] = newValue }
  }
}

/// The one delegate of the notification center.
///
/// It shows a notification while Orchard is open, and turns a tap into a
/// ``NotificationTap`` in ``taps``.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
  /// The delegate of the app. The center keeps only a weak reference, so this keeps it.
  static let shared = NotificationDelegate()

  /// How a notification shows while Orchard is open: as it does when Orchard is not.
  static let presentationOptions: UNNotificationPresentationOptions = [.banner, .list, .sound]

  /// Every tap, kept until it is read.
  let taps: AsyncStream<NotificationTap>
  private let continuation: AsyncStream<NotificationTap>.Continuation

  override init() {
    (taps, continuation) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
    super.init()
  }

  /// Adds a tap to ``taps`` for a response with `actionIdentifier` to a
  /// notification with `userInfo`. A dismissal and an action are not taps.
  func receive(actionIdentifier: String, userInfo: [AnyHashable: Any]) {
    guard actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
    let link = (userInfo[SystemNotificationRequest.linkKey] as? String).flatMap(URL.init(string:))
    continuation.yield(NotificationTap(link: link))
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    Self.presentationOptions
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse
  ) async {
    receive(
      actionIdentifier: response.actionIdentifier,
      userInfo: response.notification.request.content.userInfo
    )
  }
}
