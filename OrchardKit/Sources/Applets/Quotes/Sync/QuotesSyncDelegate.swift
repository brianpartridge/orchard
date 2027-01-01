import CloudKit
import Platform
import SQLiteData
import os

/// What Quotes does when its sync engine reports a change of the iCloud
/// account, or a full iCloud.
///
/// SQLiteData's own account change method deletes every local row of the
/// synced tables, and so does an engine with no delegate. This one deletes
/// nothing: it writes a backup, keeps every row and saves the question for the
/// user. Only the user's choice removes the favorites from this device.
final class QuotesSyncDelegate: SyncEngineDelegate {
  private let database: any DatabaseWriter
  private let files: AppletFiles
  private let keyValueStore: KeyValueStore
  private let logger: Logger

  /// Each question that the delegate saved, as it comes.
  let questions = SyncEventStream<QuotesAccountQuestion>(replaysLatest: false)
  /// Whether iCloud is full, now and at each change.
  let quotaExceeded = SyncEventStream<Bool>(replaysLatest: true)

  init(database: any DatabaseWriter, files: AppletFiles, keyValueStore: KeyValueStore, logger: Logger) {
    self.database = database
    self.files = files
    self.keyValueStore = keyValueStore
    self.logger = logger
  }

  func syncEngine(
    _ syncEngine: SyncEngine,
    accountChanged changeType: CKSyncEngine.Event.AccountChange.ChangeType
  ) async {
    switch changeType {
    case .signOut:
      accountChanged(.signOut)
    case .switchAccounts:
      accountChanged(.switchAccounts)
    case .signIn:
      // The favorites of this device sync to the new account. Nothing to ask.
      break
    @unknown default:
      // A change that this build does not know deletes nothing and asks nothing.
      logger.notice("The iCloud account changed in a way that Quotes does not know")
    }
  }

  /// Writes `Backups/account-change/when-asked.sqlite`, then saves the
  /// question and sends it. A backup that fails is logged, and the question is
  /// still saved. No row is deleted either way.
  private func accountChanged(_ change: QuotesAccountQuestion.Change) {
    do {
      try QuotesBackups.copy(database, to: QuotesBackups.whenAskedPath, files: files)
      logger.info("Wrote the backup \(QuotesBackups.whenAskedPath, privacy: .public)")
    } catch {
      logger.error(
        "Could not write the backup after an iCloud account change: \(String(describing: error), privacy: .public)"
      )
    }
    let question = QuotesAccountQuestion(change: change)
    do {
      // As an optional, the type that ``closeQuestion()`` writes, so that a
      // closed question never reads as a value that does not decode.
      try keyValueStore.set(QuotesAccountQuestion?.some(question), forKey: QuotesAccountQuestion.key)
    } catch {
      logger.error("Could not save the account question: \(String(describing: error), privacy: .public)")
    }
    questions.send(question)
  }

  /// The question that waits for an answer, also one that an earlier process saved.
  func openQuestion() -> QuotesAccountQuestion? {
    keyValueStore.value(forKey: QuotesAccountQuestion.key, default: QuotesAccountQuestion?.none)
  }

  /// Closes the question for good, after the user answered it.
  func closeQuestion() throws {
    try keyValueStore.set(QuotesAccountQuestion?.none, forKey: QuotesAccountQuestion.key)
  }

  /// Writes `Backups/account-change/before-removal.sqlite`, then removes the
  /// favorites from this device with `engine`'s `deleteLocalData()`. That
  /// stops the engine, removes the local rows of `favorites` without sending
  /// deletes to iCloud, and starts again with the account that the device has
  /// now. `deliveries` does not sync, so the days and their quotes stay.
  ///
  /// The steps are in ``removeLocalData(delete:restartIfStopped:)``.
  func removeLocalData(with engine: SyncEngine) async throws {
    try await removeLocalData(
      delete: { try await engine.deleteLocalData() },
      restartIfStopped: { [logger] in
        guard !engine.isRunning else { return }
        do {
          try await engine.start()
        } catch {
          logger.error("Could not start sync again: \(String(describing: error), privacy: .public)")
        }
      }
    )
  }

  /// Writes the backup, then removes the favorites with `delete`.
  ///
  /// When the backup fails, nothing is removed, and it throws
  /// ``QuotesRemovalError/nothingRemoved(_:)``. When `delete` fails, it
  /// counts the favorites, then calls `restartIfStopped`. SQLiteData deletes
  /// the rows in one transaction, so either every favorite went or none did.
  /// With favorites left, it throws `nothingRemoved`. With none, the removal
  /// is done. When it cannot count them, it throws the error of `delete`.
  ///
  /// - Parameters:
  ///   - delete: The engine's `deleteLocalData()`.
  ///   - restartIfStopped: Starts the engine when it does not run.
  func removeLocalData(
    delete: @Sendable () async throws -> Void,
    restartIfStopped: @Sendable () async -> Void
  ) async throws {
    do {
      try QuotesBackups.copy(database, to: QuotesBackups.beforeRemovalPath, files: files)
    } catch {
      throw QuotesRemovalError.nothingRemoved(error)
    }
    logger.info("Wrote the backup \(QuotesBackups.beforeRemovalPath, privacy: .public)")
    do {
      try await delete()
    } catch {
      logger.error("Could not delete the local data: \(String(describing: error), privacy: .public)")
      // Counted before the engine starts again, which could fetch the
      // favorites of another account.
      let remaining: Int
      do {
        remaining = try await database.read { try Favorite.all.fetchCount($0) }
      } catch let countError {
        logger.error(
          "Could not count the favorites after a failed delete: \(String(describing: countError), privacy: .public)"
        )
        await restartIfStopped()
        throw error
      }
      await restartIfStopped()
      guard remaining == 0 else { throw QuotesRemovalError.nothingRemoved(error) }
      // The favorites went, so the removal is done. If the engine did not
      // start again, it starts at the next open.
    }
    logger.notice("Removed the favorites from this device, as the user chose")
  }

  func syncEngine(_ syncEngine: SyncEngine, quotaExceeded: Bool, scope: CKDatabase.Scope) {
    // Quotes' table is private. A full shared database is another user's.
    guard scope == .private else { return }
    self.quotaExceeded.send(quotaExceeded)
  }

  /// Ends the streams, when the engine stops.
  func finish() {
    questions.finish()
    quotaExceeded.finish()
  }
}
