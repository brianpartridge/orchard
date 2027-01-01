import Foundation
import Synchronization
import os

/// The one way into HomeKit for the process. It starts the backend on first
/// use, gives every caller the newest homes, and counts the watchers of each
/// characteristic, so that two watchers share one notification.
///
/// A class with a `Mutex`, not an actor: `homes()` and `watch(_:)` are
/// synchronous, and a stream's `onTermination` is too. So a caller is counted
/// the moment it asks, and counted down the moment it stops, in order, with no
/// task for each call.
final class HomeKitHub: Sendable {
  /// The hub of the live client. Making it starts nothing.
  static let shared = HomeKitHub(backend: .live)

  private let backend: HomeKitBackend
  private let state = Mutex(State())
  /// The work that callers asked for, which the hub's task starts.
  private let commands: AsyncStream<Command>
  private let commandsContinuation: AsyncStream<Command>.Continuation
  private let logger = Logger(subsystem: "net.brianpartridge.orchard", category: "_homekit")

  init(backend: HomeKitBackend) {
    self.backend = backend
    (commands, commandsContinuation) = AsyncStream.makeStream()
  }

  /// The newest homes at once, if HomeKit gave them, then each new update.
  func homes() -> AsyncStream<HomesUpdate> {
    let (stream, continuation) = AsyncStream.makeStream(
      of: HomesUpdate.self,
      bufferingPolicy: .bufferingNewest(1)
    )
    let key = state.withLock { state in
      let key = state.nextKey()
      state.homesCallers[key] = continuation
      if let homes = state.homes {
        continuation.yield(homes)
      }
      return key
    }
    continuation.onTermination = { _ in
      self.state.withLock { _ = $0.homesCallers.removeValue(forKey: key) }
    }
    startIfNeeded()
    return stream
  }

  /// Reads one value from the accessory.
  func readValue(_ id: UUID) async throws -> CharacteristicValue? {
    startIfNeeded()
    return try await backend.read(id)
  }

  /// Writes one characteristic. After the write succeeds, each watcher of
  /// `id` gets the new value, because HomeKit may send no notification of
  /// Orchard's own write. A write that fails gives no watcher anything.
  func write(_ id: UUID, _ value: CharacteristicWrite) async throws(HomeKitWriteError) {
    startIfNeeded()
    do {
      try await backend.write(id, value)
    } catch {
      let failure = Self.writeError(error)
      switch failure {
      case .unknownCharacteristic:
        logger.error("Could not write \(id.uuidString, privacy: .public): unknown characteristic")
      case .failed(let code):
        logger.error("Could not write \(id.uuidString, privacy: .public): \(code, privacy: .public)")
      }
      throw failure
    }
    receive(.value(CharacteristicUpdate(id: id, value: CharacteristicValue(homeKitValue: value.number))))
  }

  /// The error of a write, as a ``HomeKitWriteError``. Only the code of any
  /// other error is kept: its description can name an accessory.
  private static func writeError(_ error: any Error) -> HomeKitWriteError {
    if let error = error as? HomeKitWriteError {
      return error
    }
    return .failed(code: (error as NSError).code)
  }

  /// Each value of `ids` that a read gives, then each change, until the
  /// caller stops reading.
  ///
  /// The read of an id waits until its notification is on, as in the old app,
  /// so no change between the read and the notification is lost.
  func watch(_ ids: Set<UUID>) -> AsyncStream<CharacteristicUpdate> {
    let (stream, continuation) = AsyncStream.makeStream(of: CharacteristicUpdate.self)
    let ordered = ids.sorted { $0.uuidString < $1.uuidString }
    let key = state.withLock { state in
      let key = state.nextKey()
      state.watchers[key] = Watcher(ids: ids, continuation: continuation)
      for id in ordered {
        let count = state.watchCounts[id, default: 0] + 1
        state.watchCounts[id] = count
        if count == 1 {
          want(notifications: true, for: id, in: &state)
        }
        if state.notifications[id]?.isChanging == true {
          state.notifications[id]?.readsAfterOn.append(key)
        } else {
          commandsContinuation.yield(.read(id, watcher: key))
        }
      }
      return key
    }
    continuation.onTermination = { _ in
      self.stopWatching(key, ordered)
    }
    startIfNeeded()
    return stream
  }

  private func stopWatching(_ key: Int, _ ids: [UUID]) {
    state.withLock { state in
      guard state.watchers.removeValue(forKey: key) != nil else { return }
      for id in ids {
        let count = state.watchCounts[id, default: 0] - 1
        if count > 0 {
          state.watchCounts[id] = count
        } else {
          state.watchCounts[id] = nil
          want(notifications: false, for: id, in: &state)
        }
      }
    }
  }

  /// Records that the notification of `id` should be on or off, and starts a
  /// change when none runs for `id`. A running change sees the new wish when
  /// it ends.
  private func want(notifications isOn: Bool, for id: UUID, in state: inout State) {
    var notification = state.notifications[id, default: NotificationState()]
    notification.isWanted = isOn
    if !notification.isChanging {
      notification.isChanging = true
      commandsContinuation.yield(.changeNotifications(id))
    }
    state.notifications[id] = notification
  }

  /// Starts the backend on the first call, once, also when two first calls
  /// come at the same time.
  private func startIfNeeded() {
    let isFirst = state.withLock { state in
      defer { state.isStarted = true }
      return !state.isStarted
    }
    guard isFirst else { return }
    let events = backend.start()
    // The hub outlives every caller, so its work is not a child of any of them.
    Task { await run(events) }
  }

  private func run(_ events: AsyncStream<HomeKitEvent>) async {
    await withDiscardingTaskGroup { group in
      group.addTask {
        for await event in events {
          self.receive(event)
        }
      }
      for await command in commands {
        switch command {
        case .changeNotifications(let id):
          group.addTask { await self.changeNotifications(of: id) }
        case .read(let id, let watcher):
          group.addTask { await self.read(id, for: watcher) }
        }
      }
    }
  }

  private func receive(_ event: HomeKitEvent) {
    state.withLock { state in
      switch event {
      case .homes(let update):
        state.homes = update
        for continuation in state.homesCallers.values {
          continuation.yield(update)
        }
      case .value(let update):
        for watcher in state.watchers.values where watcher.ids.contains(update.id) {
          watcher.continuation.yield(update)
        }
      }
    }
  }

  private func read(_ id: UUID, for watcher: Int) async {
    do {
      guard let value = try await backend.read(id) else { return }
      state.withLock { state in
        _ = state.watchers[watcher]?.continuation.yield(CharacteristicUpdate(id: id, value: value))
      }
    } catch {
      let error = error as NSError
      logger.error(
        "Could not read \(id.uuidString, privacy: .public): \(error.domain, privacy: .public) \(error.code, privacy: .public)"
      )
    }
  }

  /// Turns the notification of `id` on or off until it is as the watchers
  /// want. Only one runs for each id, so a notification goes off only after
  /// it went on, and a slow accessory holds up no other.
  private func changeNotifications(of id: UUID) async {
    while let isOn = nextNotificationChange(of: id) {
      do {
        try await backend.setNotifications(id, isOn)
      } catch {
        let error = error as NSError
        logger.error(
          "Could not turn notifications \(isOn ? "on" : "off", privacy: .public) for \(id.uuidString, privacy: .public): \(error.domain, privacy: .public) \(error.code, privacy: .public)"
        )
      }
    }
  }

  /// The change that `id` needs next, or `nil` when it is as the watchers
  /// want, which ends the change. Once the notification is on, it starts the
  /// reads that waited for it.
  private func nextNotificationChange(of id: UUID) -> Bool? {
    state.withLock { state in
      guard var notification = state.notifications[id] else { return nil }
      if notification.isAsked {
        for watcher in notification.readsAfterOn where state.watchers[watcher] != nil {
          commandsContinuation.yield(.read(id, watcher: watcher))
        }
        notification.readsAfterOn = []
      }
      guard notification.isWanted != notification.isAsked else {
        // Done: keep a notification that is on, and forget one that is off.
        notification.isChanging = false
        state.notifications[id] = notification.isWanted ? notification : nil
        return nil
      }
      notification.isAsked = notification.isWanted
      state.notifications[id] = notification
      return notification.isAsked
    }
  }
}

extension HomeKitHub {
  fileprivate enum Command: Sendable {
    case changeNotifications(UUID)
    case read(UUID, watcher: Int)
  }

  fileprivate struct Watcher {
    var ids: Set<UUID>
    var continuation: AsyncStream<CharacteristicUpdate>.Continuation
  }

  /// The notification of one characteristic.
  fileprivate struct NotificationState {
    /// Whether a watcher wants it on.
    var isWanted = false
    /// Whether the hub last asked HomeKit for it on. A change that failed
    /// counts too, so that the last watcher still turns it off.
    var isAsked = false
    /// Whether a change for this characteristic is running.
    var isChanging = false
    /// The watchers whose first read waits until the notification is on.
    var readsAfterOn: [Int] = []
  }

  fileprivate struct State {
    var isStarted = false
    /// The newest homes, for a caller that comes later.
    var homes: HomesUpdate?
    var homesCallers: [Int: AsyncStream<HomesUpdate>.Continuation] = [:]
    var watchers: [Int: Watcher] = [:]
    /// How many watchers each characteristic has.
    var watchCounts: [UUID: Int] = [:]
    /// Each notification that is on, or that is changing.
    var notifications: [UUID: NotificationState] = [:]
    private var lastKey = 0

    mutating func nextKey() -> Int {
      lastKey += 1
      return lastKey
    }
  }
}
