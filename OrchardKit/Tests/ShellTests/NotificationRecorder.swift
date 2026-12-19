import ComposableArchitecture
import Foundation
@_spi(AppletHost) import Platform

/// The shell's notification calls, recorded, with taps that a test makes.
final class NotificationRecorder: Sendable {
  private struct Calls {
    var delegates = 0
    var authorizationRequests = 0
    var badges: [Int] = []
    var settingsOpened = 0
  }

  private let calls = LockIsolated(Calls())
  private let taps: AsyncStream<NotificationTap>
  private let tapContinuation: AsyncStream<NotificationTap>.Continuation
  /// What the permission prompt answers. With `nil`, a request fails the test.
  private let grantsPermission: Bool?

  init(grantsPermission: Bool? = nil) {
    self.grantsPermission = grantsPermission
    (taps, tapContinuation) = AsyncStream.makeStream()
  }

  /// How many times the shell became the delegate.
  var delegates: Int { calls.value.delegates }
  /// How many times something asked for permission.
  var authorizationRequests: Int { calls.value.authorizationRequests }
  /// Every app badge, in the order the shell set them.
  var badges: [Int] { calls.value.badges }
  /// How many times something opened the system settings.
  var settingsOpened: Int { calls.value.settingsOpened }

  /// A tap on a notification with `link` in its `userInfo`, as the delegate
  /// gives it. `nil` is a notification without a link.
  func tap(_ link: String?) {
    tapContinuation.yield(NotificationTap(link: link.flatMap(URL.init(string:))))
  }

  var client: ShellNotifications {
    ShellNotifications(
      becomeDelegate: { self.calls.withValue { $0.delegates += 1 } },
      taps: { self.taps },
      requestAuthorization: {
        self.calls.withValue { $0.authorizationRequests += 1 }
        guard let granted = self.grantsPermission else {
          reportIssue("Unexpected permission request")
          return false
        }
        return granted
      },
      setBadgeCount: { count in self.calls.withValue { $0.badges.append(count) } },
      openSettings: { self.calls.withValue { $0.settingsOpened += 1 } }
    )
  }
}
