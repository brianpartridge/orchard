import Dependencies
import Foundation
import UserNotifications

/// A local notification request as the system keeps it, with the applet's
/// prefix in its names.
struct SystemNotificationRequest: Hashable, Sendable {
  /// The key in `userInfo` that holds the deep link of a notification.
  static let linkKey = "orchard.link"

  var identifier: String
  var title: String
  var body: String
  var threadIdentifier: String
  /// Empty when the request has no category.
  var categoryIdentifier: String
  /// `userInfo["orchard.link"]`, or `nil` when the request has none.
  var link: String?
  /// The components of a calendar trigger that fires once, or `nil` for any
  /// other trigger.
  var dateComponents: DateComponents?
}

extension SystemNotificationRequest {
  /// Reads the parts of `request` that Orchard writes.
  init(_ request: UNNotificationRequest) {
    let trigger = request.trigger as? UNCalendarNotificationTrigger
    self.init(
      identifier: request.identifier,
      title: request.content.title,
      body: request.content.body,
      threadIdentifier: request.content.threadIdentifier,
      categoryIdentifier: request.content.categoryIdentifier,
      link: request.content.userInfo[Self.linkKey] as? String,
      dateComponents: trigger?.repeats == false ? trigger?.dateComponents : nil
    )
  }

  /// The request to give the system.
  var userNotificationRequest: UNNotificationRequest {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.threadIdentifier = threadIdentifier
    content.categoryIdentifier = categoryIdentifier
    if let link {
      content.userInfo = [Self.linkKey: link]
    }
    return UNNotificationRequest(
      identifier: identifier,
      content: content,
      trigger: dateComponents.map { UNCalendarNotificationTrigger(dateMatching: $0, repeats: false) }
    )
  }
}

/// The `UNUserNotificationCenter` calls that ``NotificationClient`` makes,
/// behind closures.
///
/// Every call names its requests: there is no call that removes every
/// notification. Host tests use ``InMemoryNotificationCenter``, because
/// `UNUserNotificationCenter.current()` crashes in a test process.
struct SystemNotificationCenter: Sendable {
  /// Adds `request`, or replaces the pending request with its identifier.
  var add: @Sendable (_ request: SystemNotificationRequest) async throws -> Void
  /// Every pending request of the app.
  var pending: @Sendable () async -> [SystemNotificationRequest]
  /// The requests of every delivered notification of the app.
  var delivered: @Sendable () async -> [SystemNotificationRequest]
  var removePending: @Sendable (_ identifiers: [String]) async -> Void
  var removeDelivered: @Sendable (_ identifiers: [String]) async -> Void

  init(
    add: @escaping @Sendable (_ request: SystemNotificationRequest) async throws -> Void,
    pending: @escaping @Sendable () async -> [SystemNotificationRequest],
    delivered: @escaping @Sendable () async -> [SystemNotificationRequest],
    removePending: @escaping @Sendable (_ identifiers: [String]) async -> Void,
    removeDelivered: @escaping @Sendable (_ identifiers: [String]) async -> Void
  ) {
    self.add = add
    self.pending = pending
    self.delivered = delivered
    self.removePending = removePending
    self.removeDelivered = removeDelivered
  }

  /// The notification center of this app.
  static var system: SystemNotificationCenter {
    SystemNotificationCenter(
      add: { request in
        try await UNUserNotificationCenter.current().add(request.userNotificationRequest)
      },
      pending: {
        await UNUserNotificationCenter.current().pendingNotificationRequests()
          .map(SystemNotificationRequest.init)
      },
      delivered: {
        await UNUserNotificationCenter.current().deliveredNotifications()
          .map { SystemNotificationRequest($0.request) }
      },
      removePending: { identifiers in
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
      },
      removeDelivered: { identifiers in
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
      }
    )
  }
}

extension SystemNotificationCenter: DependencyKey {
  static var liveValue: SystemNotificationCenter { .system }
  /// A new in-memory center for each test.
  static var testValue: SystemNotificationCenter { InMemoryNotificationCenter().center }
}

extension DependencyValues {
  var systemNotificationCenter: SystemNotificationCenter {
    get { self[SystemNotificationCenter.self] }
    set { self[SystemNotificationCenter.self] = newValue }
  }
}

/// The pending and delivered requests of an app, in memory, for tests.
///
/// It behaves like the system center: adding an identifier that is pending
/// replaces that request in place.
final class InMemoryNotificationCenter: Sendable {
  private let state = LockIsolated<
    (pending: [SystemNotificationRequest], delivered: [SystemNotificationRequest])
  >(
    ([], [])
  )

  init(pending: [SystemNotificationRequest] = [], delivered: [SystemNotificationRequest] = []) {
    state.withValue { $0 = (pending, delivered) }
  }

  /// The pending requests, in the order they were first added.
  var pending: [SystemNotificationRequest] { state.value.pending }
  /// The requests of the delivered notifications.
  var delivered: [SystemNotificationRequest] { state.value.delivered }

  /// Delivers the pending request `identifier`, as the system does at its time.
  func deliver(_ identifier: String) {
    state.withValue { state in
      guard let index = state.pending.firstIndex(where: { $0.identifier == identifier }) else { return }
      state.delivered.append(state.pending.remove(at: index))
    }
  }

  /// Every call first yields, as a call to the real center suspends. So two
  /// callers at once can interleave, as they can on a device.
  var center: SystemNotificationCenter {
    SystemNotificationCenter(
      add: { request in
        await Task.yield()
        self.state.withValue { state in
          if let index = state.pending.firstIndex(where: { $0.identifier == request.identifier }) {
            state.pending[index] = request
          } else {
            state.pending.append(request)
          }
        }
      },
      pending: {
        await Task.yield()
        return self.pending
      },
      delivered: {
        await Task.yield()
        return self.delivered
      },
      removePending: { identifiers in
        await Task.yield()
        self.state.withValue { $0.pending.removeAll { identifiers.contains($0.identifier) } }
      },
      removeDelivered: { identifiers in
        await Task.yield()
        self.state.withValue { $0.delivered.removeAll { identifiers.contains($0.identifier) } }
      }
    )
  }
}
