import CloudKit
import Platform
import SQLiteData
import os

/// What Counter does when its sync engine reports a change of the iCloud
/// account, or a full iCloud.
///
/// SQLiteData's own account change method deletes every local row of the
/// synced tables, and so does an engine with no delegate. This one deletes
/// nothing: it writes a backup, keeps every row and saves the question for the
/// user. Only the user's choice removes the counters from this device.
final class CounterSyncDelegate: SyncEngineDelegate {
  private let database: any DatabaseWriter
  private let files: AppletFiles
  private let keyValueStore: KeyValueStore
  private let logger: Logger

  /// Each question that the delegate saved, as it comes.
  let questions = SyncEventStream<CounterAccountQuestion>(replaysLatest: false)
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
      // The counters of this device sync to the new account. Nothing to ask.
      break
    @unknown default:
      // A change that this build does not know deletes nothing and asks nothing.
      logger.notice("The iCloud account changed in a way that Counter does not know")
    }
  }

  /// Writes `Backups/account-change/when-asked.sqlite`, then saves the
  /// question and sends it. A backup that fails is logged, and the question is
  /// still saved. No row is deleted either way.
  private func accountChanged(_ change: CounterAccountQuestion.Change) {
    do {
      try CounterBackups.copy(database, to: CounterBackups.whenAskedPath, files: files)
      logger.info("Wrote the backup \(CounterBackups.whenAskedPath, privacy: .public)")
    } catch {
      logger.error(
        "Could not write the backup after an iCloud account change: \(String(describing: error), privacy: .public)"
      )
    }
    let question = CounterAccountQuestion(change: change)
    do {
      // As an optional, the type that ``closeQuestion()`` writes, so that a
      // closed question never reads as a value that does not decode.
      try keyValueStore.set(CounterAccountQuestion?.some(question), forKey: CounterAccountQuestion.key)
    } catch {
      logger.error("Could not save the account question: \(String(describing: error), privacy: .public)")
    }
    questions.send(question)
  }

  /// The question that waits for an answer, also one that an earlier process saved.
  func openQuestion() -> CounterAccountQuestion? {
    keyValueStore.value(forKey: CounterAccountQuestion.key, default: CounterAccountQuestion?.none)
  }

  /// Closes the question for good, after the user answered it.
  func closeQuestion() throws {
    try keyValueStore.set(CounterAccountQuestion?.none, forKey: CounterAccountQuestion.key)
  }

  /// Writes `Backups/account-change/before-removal.sqlite`, then removes the
  /// counters from this device with `engine`'s `deleteLocalData()`. That
  /// stops the engine, removes the local rows without sending deletes to
  /// iCloud, and starts again with the account that the device has now.
  ///
  /// When the backup fails, it throws, and nothing is removed.
  func removeLocalData(with engine: SyncEngine) async throws {
    try CounterBackups.copy(database, to: CounterBackups.beforeRemovalPath, files: files)
    logger.info("Wrote the backup \(CounterBackups.beforeRemovalPath, privacy: .public)")
    try await engine.deleteLocalData()
    logger.notice("Removed the counters from this device, as the user chose")
  }

  func syncEngine(_ syncEngine: SyncEngine, quotaExceeded: Bool, scope: CKDatabase.Scope) {
    // Counter's table is private. A full shared database is another user's.
    guard scope == .private else { return }
    self.quotaExceeded.send(quotaExceeded)
  }

  /// Ends the streams, when the engine stops.
  func finish() {
    questions.finish()
    quotaExceeded.finish()
  }
}
