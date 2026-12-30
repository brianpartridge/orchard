import AppletKit
import CloudKit

/// What Counter's root knows about its sync, for the status that it reports
/// to the shell. The rules are *Status rules* in `docs/plans/0001-icloud-sync.md`.
struct CounterSyncState: Equatable {
  /// Why nothing syncs, when the database did not open or the engine did not start.
  var problem: SyncProblem?
  /// Whether the engine sends or fetches changes now.
  var isSynchronizing = false
  /// Whether the delegate says that iCloud is full.
  var isQuotaExceeded = false
  /// How the explicit sync ended, once it has.
  var lastSync: AppletSyncStatus?
  /// The status that Counter last reported.
  var reported: AppletSyncStatus?

  /// The status to report now, or `nil` while there is none yet.
  var status: AppletSyncStatus? {
    if isSynchronizing { return .syncing }
    if let problem { return .failed(problem) }
    if isQuotaExceeded { return .failed(.iCloudFull) }
    return lastSync
  }
}

extension AppletSyncStatus {
  /// The status after an explicit sync that failed with `error`.
  ///
  /// A full iCloud is a problem. No network, no account, or iCloud asking to
  /// wait is a wait, so it shows no error. Any other error could not sync.
  static func afterSync(failingWith error: any Error) -> AppletSyncStatus {
    guard let error = error as? CKError else { return .failed(.couldNotSync) }
    switch error.code {
    case .quotaExceeded:
      return .failed(.iCloudFull)
    case .networkUnavailable, .networkFailure, .notAuthenticated, .serviceUnavailable, .zoneBusy,
      .requestRateLimited:
      return .waitingForICloud
    default:
      return .failed(.couldNotSync)
    }
  }
}
