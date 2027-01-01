import Synchronization

/// Sends each value to every stream made from it, so that each part of Comfort
/// Zone that listens gets its own stream. A copy of Counter's, as plan 0003 says.
///
/// ``finish()`` ends every stream, and each stream made after it ends at once.
final class SyncEventStream<Element: Sendable>: Sendable {
  private struct State {
    var continuations: [Int: AsyncStream<Element>.Continuation] = [:]
    var nextID = 0
    var latest: Element?
    var isFinished = false
  }

  private let state = Mutex(State())
  private let replaysLatest: Bool

  /// - Parameter replaysLatest: Whether a new stream starts with the last
  ///   value sent, so that it knows how things stand now.
  init(replaysLatest: Bool) {
    self.replaysLatest = replaysLatest
  }

  /// A new stream of the values sent from now on.
  func stream() -> AsyncStream<Element> {
    let (stream, continuation) = AsyncStream<Element>.makeStream()
    let id: Int? = state.withLock { state in
      guard !state.isFinished else { return nil }
      if replaysLatest, let latest = state.latest {
        continuation.yield(latest)
      }
      let id = state.nextID
      state.nextID += 1
      state.continuations[id] = continuation
      return id
    }
    guard let id else {
      continuation.finish()
      return stream
    }
    continuation.onTermination = { [weak self] _ in
      self?.state.withLock { _ = $0.continuations.removeValue(forKey: id) }
    }
    return stream
  }

  /// Sends `element` to every stream. After ``finish()``, it does nothing.
  func send(_ element: Element) {
    state.withLock { state in
      guard !state.isFinished else { return }
      state.latest = element
      for continuation in state.continuations.values {
        continuation.yield(element)
      }
    }
  }

  /// Ends every stream.
  func finish() {
    let continuations = state.withLock { state in
      state.isFinished = true
      defer { state.continuations = [:] }
      return Array(state.continuations.values)
    }
    // Outside the lock: finishing a stream runs its `onTermination`, which takes the lock.
    for continuation in continuations {
      continuation.finish()
    }
  }
}
