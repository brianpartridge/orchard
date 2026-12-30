import AppletKit
import ComposableArchitecture
import Foundation
@_spi(AppletHost) import Platform
import os

/// Each applet's newest sync status, kept in the shell's suite under `sync.v1`.
///
/// The statuses are by raw id. So an applet that this build does not have
/// keeps its status for a build that has it again, and a status that a newer
/// build wrote is saved again unchanged.
///
/// An applet sets its status through its `AppletContext`, from any isolation.
/// Every status except `syncing` is saved at once, so Settings, Data shows the
/// last settled status of an applet that is not open. `syncing` stays in
/// memory, in place of the saved status, until the applet settles again or
/// the shell closes or resets it, so a relaunch never shows it. Each listener of ``changes()`` gets the statuses
/// when it starts, and after each change.
final class SyncStatuses: Sendable {
  /// The key of the statuses in the shell's suite.
  static let key = "sync.v1"

  private struct State {
    /// The applets that reported `syncing` in this process and have not
    /// settled since.
    var syncing: Set<String> = []
    var continuations: [Int: AsyncStream<[String: AppletSyncStatus]>.Continuation] = [:]
    var next = 0
  }

  /// The shell's own suite.
  private let store: KeyValueStore
  private let logger: Logger
  /// Also makes each change one step: read, change, save, then tell the listeners.
  private let state = LockIsolated(State())

  /// - Parameters:
  ///   - store: The shell's own suite.
  ///   - logger: The shell's logger.
  init(store: KeyValueStore, logger: Logger) {
    self.store = store
    self.logger = logger
  }

  /// Makes `status` the newest status of the applet `id`. A status that
  /// cannot be saved is logged, and the listeners get the saved one, so they
  /// show what the next launch reads.
  func set(_ status: AppletSyncStatus, for id: AppletID) {
    state.withValue { state in
      if status == .syncing {
        state.syncing.insert(id.rawValue)
      } else {
        state.syncing.remove(id.rawValue)
        var saved = savedStatuses()
        saved[id.rawValue] = status
        do {
          try store.set(saved, forKey: Self.key)
        } catch {
          logger.error("Could not save the sync statuses: \(String(describing: error), privacy: .public)")
        }
      }
      publish(to: state)
    }
  }

  /// Gives the statuses now to every listener. Call it inside the lock, so
  /// listeners get the statuses in the order of the changes.
  private func publish(to state: State) {
    let statuses = current(state)
    for continuation in state.continuations.values {
      continuation.yield(statuses)
    }
  }

  /// Ends the `syncing` of the applet `id`, so its saved status shows again.
  /// The shell calls it when it closes the applet or stops its engine,
  /// because the applet reports nothing after that.
  func endSyncing(for id: AppletID) {
    state.withValue { state in
      guard state.syncing.remove(id.rawValue) != nil else { return }
      publish(to: state)
    }
  }

  /// A new stream of the statuses: first the statuses now, then the statuses
  /// after each change. A slow listener gets only the newest. It ends when its
  /// listener stops.
  func changes() -> AsyncStream<[String: AppletSyncStatus]> {
    let (stream, continuation) = AsyncStream<[String: AppletSyncStatus]>.makeStream(
      bufferingPolicy: .bufferingNewest(1)
    )
    let id = state.withValue { state in
      let id = state.next
      state.next += 1
      state.continuations[id] = continuation
      continuation.yield(current(state))
      return id
    }
    continuation.onTermination = { [weak self] _ in
      self?.state.withValue { _ = $0.continuations.removeValue(forKey: id) }
    }
    return stream
  }

  private func savedStatuses() -> [String: AppletSyncStatus] {
    store.value(forKey: Self.key, default: [String: AppletSyncStatus]())
  }

  /// The saved statuses, with `syncing` for each applet that syncs now. Call
  /// it inside the lock.
  private func current(_ state: State) -> [String: AppletSyncStatus] {
    var statuses = savedStatuses()
    for id in state.syncing {
      statuses[id] = .syncing
    }
    return statuses
  }
}
