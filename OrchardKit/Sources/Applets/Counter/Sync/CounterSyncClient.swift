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
  /// The question that waits for an answer, also one that came while Counter
  /// was closed or in another process.
  var openQuestion: @Sendable () -> CounterAccountQuestion? = { nil }
  /// Closes the question for good.
  var closeQuestion: @Sendable () throws -> Void
  /// Writes `Backups/account-change/before-removal.sqlite`, then removes
  /// every counter from this device and starts the engine again with the
  /// account that the device has now. It throws
  /// ``CounterRemovalError/nothingRemoved(_:)`` when the backup fails, or
  /// when the counters are still there after a failure. Another error means
  /// that Counter does not know whether they went.
  var removeLocalData: @Sendable () async throws -> Void
  /// Stops the engine, and ends every stream above.
  var stop: @Sendable () -> Void
}

/// Why the counters did not go from this device.
enum CounterRemovalError: Error {
  /// The backup before the removal failed, or the removal failed before it
  /// removed a row. Every counter is still on this device.
  case nothingRemoved(any Error)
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
    openQuestion: { nil },
    closeQuestion: {},
    removeLocalData: {},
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
      openQuestion: { delegate.openQuestion() },
      closeQuestion: { try delegate.closeQuestion() },
      removeLocalData: { try await delegate.removeLocalData(with: engine) },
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
