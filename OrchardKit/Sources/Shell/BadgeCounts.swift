import AppletKit
import ComposableArchitecture
import Foundation
@_spi(AppletHost) import Platform
import os

/// Each applet's own badge count, kept in the shell's suite under `badges.v1`.
///
/// The counts are by raw id, and only counts above zero are kept. So an
/// applet that this build does not have keeps its count for a build that has
/// it again.
///
/// An applet sets its count through its `AppletContext`, from any isolation.
/// The counts are saved at once, so the app badge is the right sum after a
/// launch, before any applet opens. Each listener of ``changes()`` gets the
/// counts when it starts, after each change that is saved, and again when the
/// user allows notifications.
final class BadgeCounts: Sendable {
  /// The key of the counts in the shell's suite.
  static let key = "badges.v1"

  private struct Listeners {
    var continuations: [Int: AsyncStream<[String: Int]>.Continuation] = [:]
    var next = 0
  }

  /// The shell's own suite.
  private let store: KeyValueStore
  private let logger: Logger
  /// Also makes each change one step: read, change, save, then tell the listeners.
  private let listeners = LockIsolated(Listeners())

  /// - Parameters:
  ///   - store: The shell's own suite.
  ///   - logger: The shell's logger.
  init(store: KeyValueStore, logger: Logger) {
    self.store = store
    self.logger = logger
  }

  /// Saves `count` as the count of the applet `id`. Zero or less removes it.
  /// A count that cannot be saved is logged and not published, so the badges
  /// always show what the next launch reads.
  func set(_ count: Int, for id: AppletID) {
    listeners.withValue { listeners in
      var counts = store.value(forKey: Self.key, default: [String: Int]())
      counts[id.rawValue] = count > 0 ? count : nil
      do {
        try store.set(counts, forKey: Self.key)
        publish(counts, to: listeners)
      } catch {
        logger.error("Could not save the badge counts: \(String(describing: error), privacy: .public)")
      }
    }
  }

  /// Gives the saved counts to every listener again, so the app sets its
  /// badge again. The system ignores the badge until the user allows it, so
  /// the shell calls this when the user does.
  func republish() {
    listeners.withValue { listeners in
      publish(store.value(forKey: Self.key, default: [String: Int]()), to: listeners)
    }
  }

  /// Gives `counts` to every listener. Call it inside the lock, so listeners
  /// get the counts in the order they were saved.
  private func publish(_ counts: [String: Int], to listeners: Listeners) {
    for continuation in listeners.continuations.values {
      continuation.yield(counts)
    }
  }

  /// The app badge for `counts`: the sum of the counts of the applets in
  /// `known`. A count of an applet that this build does not have adds nothing.
  static func sum(of counts: [String: Int], among known: Set<String>) -> Int {
    counts
      .filter { known.contains($0.key) }
      .values
      .reduce(0) { total, count in
        let (sum, overflow) = total.addingReportingOverflow(count)
        return overflow ? .max : sum
      }
  }

  /// A new stream of the counts: first the saved counts, then the counts
  /// after each change. A slow listener gets only the newest. It ends when
  /// its listener stops.
  func changes() -> AsyncStream<[String: Int]> {
    let (stream, continuation) = AsyncStream<[String: Int]>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let id = listeners.withValue { listeners in
      let id = listeners.next
      listeners.next += 1
      listeners.continuations[id] = continuation
      continuation.yield(store.value(forKey: Self.key, default: [String: Int]()))
      return id
    }
    continuation.onTermination = { [weak self] _ in
      self?.listeners.withValue { _ = $0.continuations.removeValue(forKey: id) }
    }
    return stream
  }
}
