import Foundation
import Synchronization

@testable import HomeKitClient

/// A backend with no HomeKit. A test sends HomeKit's events through
/// ``send(_:)``, and awaits each call that the hub makes on ``reads``,
/// ``notifications`` and ``writes``, so it never polls.
final class InMemoryBackend: Sendable {
  struct NotificationCall: Equatable, Sendable {
    var id: UUID
    var isOn: Bool
  }

  struct WriteCall: Equatable, Sendable {
    var id: UUID
    var value: CharacteristicWrite
  }

  struct Failure: Error {}

  /// What `read(_:)` gives for each id. An id that is not here has no value.
  let values = Mutex<[UUID: CharacteristicValue]>([:])
  /// The ids whose read throws.
  let failingReads = Mutex<Set<UUID>>([])
  /// The ids whose notification change throws.
  let failingNotifications = Mutex<Set<UUID>>([])
  /// The ids that a write knows. A write of any other id throws
  /// `unknownCharacteristic`, as the live backend's does.
  let writableIDs = Mutex<Set<UUID>>([])
  /// The ids whose write HomeKit refuses, with the code of its error.
  let failingWrites = Mutex<[UUID: Int]>([:])

  /// One element for each `read(_:)` call, before it returns or throws.
  let reads: AsyncStream<UUID>
  /// One element for each `setNotifications(_:on:)` call, before it returns or throws.
  let notifications: AsyncStream<NotificationCall>
  /// One element for each `write(_:_:)` call, before it returns or throws.
  let writes: AsyncStream<WriteCall>

  private let startCount = Mutex(0)
  private let held = Mutex(Held())
  private let events: AsyncStream<HomeKitEvent>
  private let eventsContinuation: AsyncStream<HomeKitEvent>.Continuation
  private let readsContinuation: AsyncStream<UUID>.Continuation
  private let notificationsContinuation: AsyncStream<NotificationCall>.Continuation
  private let writesContinuation: AsyncStream<WriteCall>.Continuation

  init() {
    (events, eventsContinuation) = AsyncStream.makeStream()
    (reads, readsContinuation) = AsyncStream.makeStream()
    (notifications, notificationsContinuation) = AsyncStream.makeStream()
    (writes, writesContinuation) = AsyncStream.makeStream()
  }

  /// How many times the hub started the backend.
  var starts: Int { startCount.withLock { $0 } }

  /// Sends an event, as HomeKit reports a change.
  func send(_ event: HomeKitEvent) {
    eventsContinuation.yield(event)
  }

  /// Makes each notification change of `id` wait, as a slow accessory does,
  /// until ``passNotification(of:)`` or ``releaseNotifications(of:)``.
  func holdNotifications(of id: UUID) {
    held.withLock { _ = $0.ids.insert(id) }
  }

  /// Lets one held notification change of `id` return: the one that waits,
  /// or else the next. The changes after it wait again.
  func passNotification(of id: UUID) {
    let waiting = held.withLock { held -> CheckedContinuation<Void, Never>? in
      guard let first = held.waiting[id]?.first else {
        held.passes[id, default: 0] += 1
        return nil
      }
      held.waiting[id]?.removeFirst()
      return first
    }
    waiting?.resume()
  }

  /// Lets each held notification change of `id`, and each later one, return.
  func releaseNotifications(of id: UUID) {
    let waiting = held.withLock { held in
      held.ids.remove(id)
      return held.waiting.removeValue(forKey: id) ?? []
    }
    for continuation in waiting {
      continuation.resume()
    }
  }

  private func waitIfHeld(_ id: UUID) async {
    await withCheckedContinuation { continuation in
      let isHeld = held.withLock { held in
        guard held.ids.contains(id) else { return false }
        if let passes = held.passes[id], passes > 0 {
          held.passes[id] = passes - 1
          return false
        }
        held.waiting[id, default: []].append(continuation)
        return true
      }
      if !isHeld {
        continuation.resume()
      }
    }
  }

  private struct Held {
    var ids: Set<UUID> = []
    /// Changes that ``passNotification(of:)`` let through before they came.
    var passes: [UUID: Int] = [:]
    var waiting: [UUID: [CheckedContinuation<Void, Never>]] = [:]
  }

  var backend: HomeKitBackend {
    HomeKitBackend(
      start: {
        self.startCount.withLock { $0 += 1 }
        return self.events
      },
      read: { id in
        self.readsContinuation.yield(id)
        if self.failingReads.withLock({ $0.contains(id) }) { throw Failure() }
        return self.values.withLock { $0[id] }
      },
      setNotifications: { id, isOn in
        self.notificationsContinuation.yield(NotificationCall(id: id, isOn: isOn))
        await self.waitIfHeld(id)
        if self.failingNotifications.withLock({ $0.contains(id) }) { throw Failure() }
      },
      write: { id, value in
        self.writesContinuation.yield(WriteCall(id: id, value: value))
        guard self.writableIDs.withLock({ $0.contains(id) }) else {
          throw HomeKitWriteError.unknownCharacteristic
        }
        if let code = self.failingWrites.withLock({ $0[id] }) {
          throw HomeKitWriteError.failed(code: code)
        }
      }
    )
  }
}

/// A watch that a test can stop, as an applet's effect stops when it is
/// cancelled.
struct Watch {
  /// Each update of the watch, in order.
  var updates: AsyncStream<CharacteristicUpdate>.Iterator
  private let task: Task<Void, Never>

  init(_ ids: Set<UUID>, of hub: HomeKitHub) {
    let stream = hub.watch(ids)
    let (updates, continuation) = AsyncStream.makeStream(of: CharacteristicUpdate.self)
    self.updates = updates.makeAsyncIterator()
    task = Task {
      for await update in stream {
        continuation.yield(update)
      }
      continuation.finish()
    }
  }

  /// The next update of the watch.
  mutating func next() async -> CharacteristicUpdate? {
    await updates.next()
  }

  /// Stops reading, and returns when the hub has been told: a cancelled
  /// stream calls its `onTermination` before it ends.
  func stop() async {
    task.cancel()
    await task.value
  }
}
