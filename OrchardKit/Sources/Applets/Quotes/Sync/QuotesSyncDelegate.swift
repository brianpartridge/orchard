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
      // As an optional, as Counter writes it, so that a question closed later
      // by writing `nil` never reads as a value that does not decode.
      try keyValueStore.set(QuotesAccountQuestion?.some(question), forKey: QuotesAccountQuestion.key)
    } catch {
      logger.error("Could not save the account question: \(String(describing: error), privacy: .public)")
    }
    questions.send(question)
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
