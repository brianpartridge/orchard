import AppletKit
import Dependencies
import Foundation

/// One applet's local notifications.
///
/// Every request the client schedules has the identifier `<id>.<request id>`,
/// the thread `<id>`, the category `<id>.<category>`, and its link in
/// `userInfo["orchard.link"]`. Every list and every removal keeps to that
/// prefix, so an applet can never see, replace or remove another applet's
/// requests. There is no call that removes every notification.
///
/// The applet may keep at most its manifest's budget of pending requests.
/// iOS keeps only the 64 soonest for the whole app, so this keeps one applet
/// from pushing out another's.
///
/// Only the shell makes a client for an applet, in the applet's dependency scope.
public struct NotificationClient: Sendable {
  fileprivate struct Scope: Sendable {
    let id: AppletID
    let budget: Int
    let center: SystemNotificationCenter
    let turn: NotificationTurn

    /// `<id>.`. Ids have no full stop, so no other applet's prefix starts with it.
    var prefix: String { "\(id.rawValue)." }

    func owns(_ request: SystemNotificationRequest) -> Bool {
      request.identifier.hasPrefix(prefix)
    }
  }

  /// `nil` outside an applet's dependency scope.
  private let scope: Scope?

  private init(scope: Scope?) {
    self.scope = scope
  }

  /// The notifications of the applet that `manifest` describes, on `center`.
  /// Its budget is the manifest's, so an applet without the capability has none.
  ///
  /// Every client of one applet must get the same `turn`, or the budget no
  /// longer holds. Whoever builds the applet's scope makes one turn and keeps
  /// it with the scope, so every client of the applet shares it.
  static func live(
    for manifest: AppletManifest,
    center: SystemNotificationCenter,
    turn: NotificationTurn
  ) -> NotificationClient {
    live(id: manifest.id, budget: manifest.notificationBudget, center: center, turn: turn)
  }

  /// The notifications of the applet `id`, with `budget`, on `center`. This
  /// also works for an applet that is not in this build.
  static func live(
    id: AppletID,
    budget: Int,
    center: SystemNotificationCenter,
    turn: NotificationTurn
  ) -> NotificationClient {
    NotificationClient(scope: Scope(id: id, budget: max(0, budget), center: center, turn: turn))
  }

  /// A client that belongs to no applet. Every call reports an issue and throws.
  public static var unscoped: NotificationClient { NotificationClient(scope: nil) }

  /// Schedules `notification`, or replaces the pending one with its id.
  ///
  /// - Throws: ``NotificationClientError/overBudget(budget:)`` when the applet
  ///   already has its budget of pending requests and none of them has this
  ///   id. Nothing changes then.
  public func schedule(_ notification: AppletNotification) async throws {
    let scope = try scoped()
    let request = SystemNotificationRequest(notification, in: scope)
    try await scope.turn.run {
      let pending = await scope.center.pending().filter(scope.owns).map(\.identifier)
      guard pending.contains(request.identifier) || pending.count < scope.budget else {
        throw NotificationClientError.overBudget(budget: scope.budget)
      }
      try await scope.center.add(request)
    }
  }

  /// The applet's pending notifications.
  public func pending() async throws -> [AppletNotification] {
    let scope = try scoped()
    return try await scope.turn.run {
      await scope.center.pending().compactMap { AppletNotification($0, in: scope) }
    }
  }

  /// The applet's notifications that the system delivered and still shows.
  public func delivered() async throws -> [AppletNotification] {
    let scope = try scoped()
    return try await scope.turn.run {
      await scope.center.delivered().compactMap { AppletNotification($0, in: scope) }
    }
  }

  /// Removes the applet's pending and delivered notifications with these ids.
  public func cancel(ids: [String]) async throws {
    let scope = try scoped()
    let identifiers = ids.map { scope.prefix + $0 }
    try await scope.turn.run {
      await scope.center.removePending(identifiers)
      await scope.center.removeDelivered(identifiers)
    }
  }

  /// Removes every pending and delivered notification of the applet, and no other.
  ///
  /// The system can deliver a pending request after the lists are read, so
  /// both removals name every id of both lists.
  public func cancelAll() async throws {
    let scope = try scoped()
    try await scope.turn.run {
      let pending = await scope.center.pending().filter(scope.owns).map(\.identifier)
      let delivered = await scope.center.delivered().filter(scope.owns).map(\.identifier)
      let identifiers = Array(Set(pending).union(delivered))
      await scope.center.removePending(identifiers)
      await scope.center.removeDelivered(identifiers)
    }
  }

  private func scoped() throws -> Scope {
    guard let scope else {
      reportIssue("NotificationClient was used outside an applet's dependency scope.")
      throw NotificationClientError.notScoped
    }
    return scope
  }
}

public enum NotificationClientError: Error, Equatable, Sendable {
  /// The applet already has this many pending notifications, its budget.
  case overBudget(budget: Int)
  /// Nothing set up notifications for an applet in this dependency scope.
  case notScoped
}

extension NotificationClient: DependencyKey {
  /// The shell sets the real value in each applet's scope.
  public static var liveValue: NotificationClient { .unscoped }
  public static var testValue: NotificationClient { .unscoped }
}

extension DependencyValues {
  public var notifications: NotificationClient {
    get { self[NotificationClient.self] }
    set { self[NotificationClient.self] = newValue }
  }
}

extension SystemNotificationRequest {
  fileprivate init(_ notification: AppletNotification, in scope: NotificationClient.Scope) {
    self.init(
      identifier: scope.prefix + notification.id,
      title: notification.title,
      body: notification.body,
      threadIdentifier: scope.id.rawValue,
      categoryIdentifier: notification.category.map { scope.prefix + $0 } ?? "",
      link: notification.link.absoluteString,
      dateComponents: notification.dateComponents
    )
  }
}

extension AppletNotification {
  /// The applet's view of `request`, or `nil` when it is another applet's
  /// request or lacks a part that the client always writes. Such a request
  /// still counts against the budget, and `cancelAll()` still removes it.
  fileprivate init?(_ request: SystemNotificationRequest, in scope: NotificationClient.Scope) {
    guard
      scope.owns(request),
      let link = request.link.flatMap(URL.init(string:)),
      let dateComponents = request.dateComponents
    else { return nil }
    self.init(
      id: String(request.identifier.dropFirst(scope.prefix.count)),
      title: request.title,
      body: request.body,
      dateComponents: dateComponents,
      link: link,
      category: request.categoryIdentifier.hasPrefix(scope.prefix)
        ? String(request.categoryIdentifier.dropFirst(scope.prefix.count))
        : nil
    )
  }
}

/// Runs one applet's notification calls one at a time, in the order they came.
///
/// An actor alone is not enough: it lets a second call in at each `await`, so
/// two schedules could both count, then both add. Here a call holds the turn
/// across its awaits, so "count, then add" is one step. Each applet needs one
/// turn that all its clients share.
actor NotificationTurn {
  private var isTaken = false
  private var waiting: [CheckedContinuation<Void, Never>] = []

  /// Waits for the turn, runs `operation`, and hands the turn to the next caller.
  func run<Value: Sendable>(_ operation: @Sendable () async throws -> Value) async throws -> Value {
    if isTaken {
      // The caller that hands over the turn keeps `isTaken` set for this one.
      await withCheckedContinuation { waiting.append($0) }
    } else {
      isTaken = true
    }
    defer { handOver() }
    return try await operation()
  }

  private func handOver() {
    if waiting.isEmpty {
      isTaken = false
    } else {
      waiting.removeFirst().resume()
    }
  }
}
