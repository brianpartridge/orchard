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
  /// Whether Counter has an engine, and when not, why.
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

/// Whether Counter has a sync engine.
enum CounterSyncEngineStatus: Equatable, Sendable {
  /// No engine: the build has no CloudKit, or the database did not open.
  case off
  /// Counter made its engine. SQLiteData starts it at once, unless its
  /// context is a test one.
  case created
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
  static let failedToStart = {
    var client = CounterSyncClient.off
    client.engineStatus = { .failedToStart }
    return client
  }()

  /// The engine `engine`, with its delegate `delegate`.
  static func live(engine: SyncEngine, delegate: CounterSyncDelegate) -> CounterSyncClient {
    CounterSyncClient(
      engineStatus: { .created },
      isSynchronizing: {
        Observations.untilFinished {
          engine.isRunning ? .next(engine.isSynchronizing) : .finish
        }
        .eraseToStream()
      },
      isQuotaExceeded: { delegate.quotaExceeded.stream() },
      syncChanges: {
        // A sync that ends after `stop()`, with or without an error, reports nothing.
        do {
          try await engine.syncChanges()
        } catch {
          guard engine.isRunning else { throw CancellationError() }
          throw error
        }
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
