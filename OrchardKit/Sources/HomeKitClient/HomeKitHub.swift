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
  static let shared = HomeKitHub(backend: .unavailable)

  private let backend: HomeKitBackend
  private let state = Mutex(State())
  /// Each notification change and read, in the order that callers asked.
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

  /// Each value of `ids` that a read gives, then each change, until the
  /// caller stops reading.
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
          commandsContinuation.yield(.setNotifications(id, isOn: true))
        }
        commandsContinuation.yield(.read(id, watcher: key))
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
          commandsContinuation.yield(.setNotifications(id, isOn: false))
        }
      }
    }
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
        case .setNotifications(let id, let isOn):
          // One at a time, so that a notification goes off only after it went on.
          await setNotifications(id, isOn)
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

  private func setNotifications(_ id: UUID, _ isOn: Bool) async {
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

extension HomeKitHub {
  fileprivate enum Command: Sendable {
    case setNotifications(UUID, isOn: Bool)
    case read(UUID, watcher: Int)
  }

  fileprivate struct Watcher {
    var ids: Set<UUID>
    var continuation: AsyncStream<CharacteristicUpdate>.Continuation
  }

  fileprivate struct State {
    var isStarted = false
    /// The newest homes, for a caller that comes later.
    var homes: HomesUpdate?
    var homesCallers: [Int: AsyncStream<HomesUpdate>.Continuation] = [:]
    var watchers: [Int: Watcher] = [:]
    /// How many watchers each characteristic has.
    var watchCounts: [UUID: Int] = [:]
    private var lastKey = 0

    mutating func nextKey() -> Int {
      lastKey += 1
      return lastKey
    }
  }
}
