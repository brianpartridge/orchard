import ConcurrencyExtras
import Dependencies
import DependenciesMacros
import Observation
import SQLiteData

/// Counter's sync engine, as its root sees it. Counter sets it in
/// `prepareDependencies(_:)`, in its own scope. It never uses
/// `\.defaultSyncEngine`, which SQLiteData means to be one engine for the
/// whole app.
@DependencyClient
struct CounterSyncClient: Sendable {
  /// Whether the engine runs, and when not, why.
  var engineStatus: @Sendable () -> CounterSyncEngineStatus = { .off }
  /// Whether the engine sends or fetches changes, now and at each change. It
  /// ends when the engine stops.
  var isSynchronizing: @Sendable () -> AsyncStream<Bool> = { .finished }
  /// Whether iCloud is full, now and at each change. It ends when the engine stops.
  var isQuotaExceeded: @Sendable () -> AsyncStream<Bool> = { .finished }
  /// Sends the changes of this device, then fetches those of iCloud. It throws
  /// CloudKit's error, or `CancellationError` when the engine stopped meanwhile.
  var syncChanges: @Sendable () async throws -> Void
  /// Each question after a change of the iCloud account, as it comes. It ends
  /// when the engine stops.
  var accountQuestions: @Sendable () -> AsyncStream<CounterAccountQuestion> = { .finished }
  /// Stops the engine, and ends every stream above.
  var stop: @Sendable () -> Void
}

/// Whether Counter's sync engine runs.
enum CounterSyncEngineStatus: Equatable, Sendable {
  /// No engine: the build has no CloudKit, or the database did not open.
  case off
  /// The engine runs.
  case running
  /// The engine's `init` threw. Counter still opens, and its data is safe.
  case failedToStart
}

extension CounterSyncClient {
  /// No engine. Nothing syncs.
  static let off = CounterSyncClient(
    engineStatus: { .off },
    isSynchronizing: { .finished },
    isQuotaExceeded: { .finished },
    syncChanges: {},
    accountQuestions: { .finished },
    stop: {}
  )

  /// An engine that did not start. Nothing syncs.
  static let failedToStart = CounterSyncClient(
    engineStatus: { .failedToStart },
    isSynchronizing: { .finished },
    isQuotaExceeded: { .finished },
    syncChanges: {},
    accountQuestions: { .finished },
    stop: {}
  )

  /// The engine `engine`, with its delegate `delegate`.
  static func live(engine: SyncEngine, delegate: CounterSyncDelegate) -> CounterSyncClient {
    CounterSyncClient(
      engineStatus: { .running },
      isSynchronizing: {
        Observations.untilFinished {
          engine.isRunning ? .next(engine.isSynchronizing) : .finish
        }
        .eraseToStream()
      },
      isQuotaExceeded: { delegate.quotaExceeded.stream() },
      syncChanges: {
        try await engine.syncChanges()
        // A sync that ends after `stop()` reports nothing.
        guard engine.isRunning else { throw CancellationError() }
      },
      accountQuestions: { delegate.questions.stream() },
      stop: {
        engine.stop()
        delegate.finish()
      }
    )
  }
}

extension CounterSyncClient: DependencyKey {
  /// A scope that Counter did not prepare has no engine.
  static let liveValue = CounterSyncClient.off
  /// Each endpoint fails the test that calls it, unless the test sets it.
  static let testValue = CounterSyncClient()
}

extension DependencyValues {
  /// Counter's own sync engine.
  var counterSync: CounterSyncClient {
    get { self[CounterSyncClient.self] }
    set { self[CounterSyncClient.self] = newValue }
  }
}
