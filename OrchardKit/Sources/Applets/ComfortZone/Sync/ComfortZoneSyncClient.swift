import ConcurrencyExtras
import Dependencies
import DependenciesMacros
import Observation
import SQLiteData

/// Comfort Zone's sync engine, as its root sees it. Comfort Zone sets it in
/// `prepareDependencies(_:)`, in its own scope. It never uses
/// `\.defaultSyncEngine`, which SQLiteData means to be one engine for the
/// whole app. A copy of Counter's, as plan 0003 says.
@DependencyClient
struct ComfortZoneSyncClient: Sendable {
  /// Whether Comfort Zone has an engine, and when not, why.
  var engineStatus: @Sendable () -> ComfortZoneSyncEngineStatus = { .off }
  /// Whether the engine sends or fetches changes, now and at each change. It
  /// ends when the engine stops.
  var isSynchronizing: @Sendable () -> AsyncStream<Bool> = { .finished }
  /// Whether iCloud is full, now and at each change. It ends when the engine stops.
  var isQuotaExceeded: @Sendable () -> AsyncStream<Bool> = { .finished }
  /// Sends the changes of this device, then fetches those of iCloud. It throws
  /// CloudKit's error, or `CancellationError` when the engine stopped meanwhile.
  var syncChanges: @Sendable () async throws -> Void
  /// Each question after a change of the iCloud account, as it comes. It ends
  /// when the engine stops. #268 asks it.
  var accountQuestions: @Sendable () -> AsyncStream<ComfortZoneAccountQuestion> = { .finished }
  /// Stops the engine, and ends every stream above.
  var stop: @Sendable () -> Void
}

/// Whether Comfort Zone has a sync engine.
enum ComfortZoneSyncEngineStatus: Equatable, Sendable {
  /// No engine: the build has no CloudKit, or the database did not open.
  case off
  /// Comfort Zone made its engine. SQLiteData starts it at once, unless its
  /// context is a test one.
  case created
  /// The engine's `init` threw. Comfort Zone still opens, and its data is safe.
  case failedToStart
}

extension ComfortZoneSyncClient {
  /// No engine. Nothing syncs.
  static let off = ComfortZoneSyncClient(
    engineStatus: { .off },
    isSynchronizing: { .finished },
    isQuotaExceeded: { .finished },
    syncChanges: {},
    accountQuestions: { .finished },
    stop: {}
  )

  /// An engine that did not start. Nothing syncs.
  static let failedToStart = {
    var client = ComfortZoneSyncClient.off
    client.engineStatus = { .failedToStart }
    return client
  }()

  /// The engine `engine`, with its delegate `delegate`.
  static func live(engine: SyncEngine, delegate: ComfortZoneSyncDelegate) -> ComfortZoneSyncClient {
    ComfortZoneSyncClient(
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

extension ComfortZoneSyncClient: DependencyKey {
  /// A scope that Comfort Zone did not prepare has no engine.
  static let liveValue = ComfortZoneSyncClient.off
  /// Each endpoint fails the test that calls it, unless the test sets it.
  static let testValue = ComfortZoneSyncClient()
}

extension DependencyValues {
  /// Comfort Zone's own sync engine.
  var comfortZoneSync: ComfortZoneSyncClient {
    get { self[ComfortZoneSyncClient.self] }
    set { self[ComfortZoneSyncClient.self] = newValue }
  }
}
