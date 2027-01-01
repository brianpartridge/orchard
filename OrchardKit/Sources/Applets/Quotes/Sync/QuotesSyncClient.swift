import ConcurrencyExtras
import Dependencies
import DependenciesMacros
import Observation
import SQLiteData

/// Quotes' sync engine, as its root sees it. Quotes sets it in
/// `prepareDependencies(_:)`, in its own scope. It never uses
/// `\.defaultSyncEngine`, which SQLiteData means to be one engine for the
/// whole app.
@DependencyClient
struct QuotesSyncClient: Sendable {
  /// Whether Quotes has an engine, and when not, why.
  var engineStatus: @Sendable () -> QuotesSyncEngineStatus = { .off }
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
  var accountQuestions: @Sendable () -> AsyncStream<QuotesAccountQuestion> = { .finished }
  /// Stops the engine, and ends every stream above.
  var stop: @Sendable () -> Void
}

/// Whether Quotes has a sync engine.
enum QuotesSyncEngineStatus: Equatable, Sendable {
  /// No engine: the build has no CloudKit, or the database did not open.
  case off
  /// Quotes made its engine. SQLiteData starts it at once, unless its
  /// context is a test one.
  case created
  /// The engine's `init` threw. Quotes still opens, and its data is safe.
  case failedToStart
}

extension QuotesSyncClient {
  /// No engine. Nothing syncs.
  static let off = QuotesSyncClient(
    engineStatus: { .off },
    isSynchronizing: { .finished },
    isQuotaExceeded: { .finished },
    syncChanges: {},
    accountQuestions: { .finished },
    stop: {}
  )

  /// An engine that did not start. Nothing syncs.
  static let failedToStart = {
    var client = QuotesSyncClient.off
    client.engineStatus = { .failedToStart }
    return client
  }()

  /// The engine `engine`, with its delegate `delegate`.
  static func live(engine: SyncEngine, delegate: QuotesSyncDelegate) -> QuotesSyncClient {
    QuotesSyncClient(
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

extension QuotesSyncClient: DependencyKey {
  /// A scope that Quotes did not prepare has no engine.
  static let liveValue = QuotesSyncClient.off
  /// No engine, as in a build without CloudKit. Most of Quotes' tests send the
  /// root's `.task`, which asks the client, and are not about sync. A test of
  /// sync sets the client that it needs.
  static let testValue = QuotesSyncClient.off
}

extension DependencyValues {
  /// Quotes' own sync engine.
  var quotesSync: QuotesSyncClient {
    get { self[QuotesSyncClient.self] }
    set { self[QuotesSyncClient.self] = newValue }
  }
}
