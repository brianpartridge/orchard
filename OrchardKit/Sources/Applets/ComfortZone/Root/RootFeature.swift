import AppletKit
import ComposableArchitecture
import Platform
import os

/// The root of Comfort Zone. It shows Loading until it follows HomeKit's
/// homes, which a later ticket adds. While it shows, it syncs once and
/// reports the sync status to the shell.
@Reducer struct RootFeature {
  /// What the root shows.
  enum Content: Equatable, Sendable {
    /// HomeKit has not answered yet.
    case loading
  }

  @ObservableState struct State: Equatable {
    var content: Content = .loading
    /// Whether Comfort Zone's database opened. When it did not, nothing syncs.
    var databaseStatus: ComfortZoneDatabaseStatus
    /// What Comfort Zone knows about its sync, for the status it reports.
    var sync = ComfortZoneSyncState()

    init(databaseStatus: ComfortZoneDatabaseStatus) {
      self.databaseStatus = databaseStatus
    }
  }

  enum Action: ViewAction {
    /// A link opened Comfort Zone at `route`.
    case open(ComfortZoneRoute)
    case sync(Sync)
    case view(View)

    /// What the sync engine said.
    @CasePathable
    enum Sync: Equatable {
      /// The explicit sync ended with this status.
      case finished(AppletSyncStatus)
      /// iCloud became full, or no longer is.
      case quotaExceededChanged(Bool)
      /// The engine started or stopped sending or fetching changes.
      case synchronizingChanged(Bool)
    }

    @CasePathable
    enum View: Equatable {
      /// The root appeared. Comfort Zone syncs once, and watches the engine while it shows.
      case task
    }
  }

  @Dependency(\.appletContext) var appletContext
  @Dependency(\.appletLogger) var logger
  @Dependency(\.comfortZoneSync) var comfortZoneSync

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .open(.root):
        // The root link keeps what is open, such as the chosen home and a sheet.
        return .none

      case .sync(.finished(let status)):
        state.sync.lastSync = status
        return reportSyncStatus(&state)

      case .sync(.quotaExceededChanged(let isQuotaExceeded)):
        state.sync.isQuotaExceeded = isQuotaExceeded
        return reportSyncStatus(&state)

      case .sync(.synchronizingChanged(let isSynchronizing)):
        state.sync.isSynchronizing = isSynchronizing
        return reportSyncStatus(&state)

      case .view(.task):
        return startSync(&state)
      }
    }
  }

  /// Reports the status that a database or an engine that is not there gives.
  /// With an engine, it syncs once and watches the engine until the root goes
  /// or the engine stops. With the database open, a build without CloudKit
  /// reports nothing.
  private func startSync(_ state: inout State) -> Effect<Action> {
    guard state.databaseStatus == .open else {
      state.sync.problem = .dataUnavailable
      return reportSyncStatus(&state)
    }
    switch comfortZoneSync.engineStatus() {
    case .off:
      return .none
    case .failedToStart:
      state.sync.problem = .couldNotStart
      return reportSyncStatus(&state)
    case .created:
      return .merge(
        .run { [comfortZoneSync] send in
          for await isSynchronizing in comfortZoneSync.isSynchronizing() {
            await send(.sync(.synchronizingChanged(isSynchronizing)))
          }
        },
        .run { [comfortZoneSync] send in
          for await isQuotaExceeded in comfortZoneSync.isQuotaExceeded() {
            await send(.sync(.quotaExceededChanged(isQuotaExceeded)))
          }
        },
        .run { [comfortZoneSync, logger] send in
          do {
            try await comfortZoneSync.syncChanges()
            await send(.sync(.finished(.upToDate)))
          } catch is CancellationError {
            // The root went, or the engine stopped. Nothing to report.
          } catch {
            logger.error("Could not sync: \(ComfortZoneSync.logDescription(of: error), privacy: .public)")
            await send(.sync(.finished(.afterSync(failingWith: error))))
          }
        }
      )
    }
  }

  /// Gives the shell the status from ``ComfortZoneSyncState/status``, when it changed.
  private func reportSyncStatus(_ state: inout State) -> Effect<Action> {
    guard let status = state.sync.status, status != state.sync.reported else { return .none }
    state.sync.reported = status
    state.sync.reportCount += 1
    let number = state.sync.reportCount
    return .run { [appletContext, reports = state.sync.reports] _ in
      reports.report(status, number: number, to: appletContext.setSyncStatus)
    }
  }
}
