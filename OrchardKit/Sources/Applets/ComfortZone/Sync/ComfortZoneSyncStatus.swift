import AppletKit
import CloudKit
import ConcurrencyExtras

/// What Comfort Zone's root knows about its sync, for the status that it
/// reports to the shell. The rules are *Status rules* in
/// `docs/plans/0001-icloud-sync.md`. A copy of Counter's, as plan 0003 says.
struct ComfortZoneSyncState: Equatable {
  /// Why nothing syncs, when the database did not open or the engine did not start.
  var problem: SyncProblem?
  /// Whether the engine sends or fetches changes now.
  var isSynchronizing = false
  /// Whether the delegate says that iCloud is full.
  var isQuotaExceeded = false
  /// How the explicit sync ended, once it has.
  var lastSync: AppletSyncStatus?
  /// The status that Comfort Zone last reported.
  var reported: AppletSyncStatus?
  /// How many statuses Comfort Zone has reported. Each report carries its number.
  var reportCount = 0
  /// Gives the shell only the newest report, whatever order the reports run in.
  /// It lives in state, not in a dependency, because its numbers belong to one
  /// root: the next root counts from 1 again, and a dependency could outlive
  /// this one and drop every report of the next.
  let reports = SyncStatusReports()

  /// The status to report now, or `nil` while there is none yet.
  var status: AppletSyncStatus? {
    if isSynchronizing { return .syncing }
    if let problem { return .failed(problem) }
    if isQuotaExceeded { return .failed(.iCloudFull) }
    return lastSync
  }
}

/// Gives the shell the statuses of one root in the order the root chose them.
///
/// Each report runs in its own effect, and effects run in no fixed order. So
/// a quick Syncing, then Up to date, could reach the shell reversed, and the
/// shell would keep Syncing. Each report carries its number, and a report
/// older than the last one given is dropped.
final class SyncStatusReports: Equatable, Sendable {
  private let lastNumber = LockIsolated(0)

  /// Gives `status` to `setSyncStatus`, unless a report numbered after
  /// `number` already went.
  func report(
    _ status: AppletSyncStatus,
    number: Int,
    to setSyncStatus: @Sendable (AppletSyncStatus) -> Void
  ) {
    lastNumber.withValue { lastNumber in
      guard number > lastNumber else { return }
      lastNumber = number
      // Inside the lock, so that a newer report cannot go first.
      setSyncStatus(status)
    }
  }

  /// One root has one of these, from its state, for as long as it lives.
  static func == (lhs: SyncStatusReports, rhs: SyncStatusReports) -> Bool {
    lhs === rhs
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
