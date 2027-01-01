import CloudKit
import Platform
import SQLiteData
import os

/// What Comfort Zone does when its sync engine reports a change of the iCloud
/// account, or a full iCloud. A copy of Counter's, as plan 0003 says.
///
/// SQLiteData's own account change method deletes every local row of the
/// synced tables, and so does an engine with no delegate. This one deletes
/// nothing: it writes a backup, keeps every row and saves the question for the
/// user. Only the user's choice removes the presets and favorite zones from
/// this device.
final class ComfortZoneSyncDelegate: SyncEngineDelegate {
  private let database: any DatabaseWriter
  private let files: AppletFiles
  private let keyValueStore: KeyValueStore
  private let logger: Logger

  /// Each question that the delegate saved, as it comes.
  let questions = SyncEventStream<ComfortZoneAccountQuestion>(replaysLatest: false)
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
      // The presets and favorites of this device sync to the new account. Nothing to ask.
      break
    @unknown default:
      // A change that this build does not know deletes nothing and asks nothing.
      logger.notice("The iCloud account changed in a way that Comfort Zone does not know")
    }
  }

  /// Writes `Backups/account-change/when-asked.sqlite`, then saves the
  /// question and sends it. A backup that fails is logged, and the question is
  /// still saved. No row is deleted either way.
  private func accountChanged(_ change: ComfortZoneAccountQuestion.Change) {
    do {
      try ComfortZoneBackups.copy(database, to: ComfortZoneBackups.whenAskedPath, files: files)
      logger.info("Wrote the backup \(ComfortZoneBackups.whenAskedPath, privacy: .public)")
    } catch {
      logger.error(
        "Could not write the backup after an iCloud account change: \(String(describing: error), privacy: .public)"
      )
    }
    let question = ComfortZoneAccountQuestion(change: change)
    do {
      // As an optional, the type that Counter's `closeQuestion()` writes, so
      // that when #268 closes a question, it never reads as a value that does
      // not decode.
      try keyValueStore.set(
        ComfortZoneAccountQuestion?.some(question),
        forKey: ComfortZoneAccountQuestion.key
      )
    } catch {
      logger.error("Could not save the account question: \(String(describing: error), privacy: .public)")
    }
    questions.send(question)
  }

  func syncEngine(_ syncEngine: SyncEngine, quotaExceeded: Bool, scope: CKDatabase.Scope) {
    // Comfort Zone's tables are private. A full shared database is another user's.
    guard scope == .private else { return }
    self.quotaExceeded.send(quotaExceeded)
  }

  /// Ends the streams, when the engine stops.
  func finish() {
    questions.finish()
    quotaExceeded.finish()
  }
}
