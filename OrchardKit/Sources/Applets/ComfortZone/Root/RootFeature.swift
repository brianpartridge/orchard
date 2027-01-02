import AppletKit
import ComposableArchitecture
import Foundation
import HomeKitClient
import Platform
import SQLiteData
import os

/// The root of Comfort Zone. It follows HomeKit's homes while it is on
/// screen, shows Loading, No access or No homes, and opens the chosen home.
/// While it shows, it syncs once and reports the sync status to the shell.
/// It runs each apply to a zone, so closing a sheet never stops one.
@Reducer struct RootFeature {
  /// What the root shows. The first case that matches wins.
  enum Content: Equatable, Sendable {
    /// HomeKit has not answered yet.
    case loading
    /// Orchard may not read the user's Home data.
    case noAccess
    /// Orchard may read the Home data, and there is no home.
    case noHomes
    /// The zones of the chosen home.
    case dashboard(Home)
  }

  @ObservableState struct State: Equatable {
    /// The alert that names the accessories that did not change.
    @Presents var alert: AlertState<Action.Alert>?
    /// Manage Presets, a sheet over every state of the root.
    @Presents var managePresets: ManagePresetsFeature.State?
    /// Whether Manage Presets waits for the alert on screen to close. It
    /// opens then, so the alert's names are not lost.
    var managePresetsWaitsForAlert = false
    /// The newest update from HomeKit. `nil` until HomeKit first answers.
    var update: HomesUpdate?
    /// The id of the home on screen. It follows ``HomeSelection/chosenHomeID(in:current:lastUsed:)``.
    var chosenHomeID: UUID?
    /// Whether Comfort Zone's database opened. When it did not, nothing syncs.
    var databaseStatus: ComfortZoneDatabaseStatus
    /// What Comfort Zone knows about its sync, for the status it reports.
    var sync = ComfortZoneSyncState()
    /// The zones of the chosen home, or `nil` when no home is chosen.
    var dashboard: DashboardFeature.State?
    /// The zones that an apply runs for, also those of other homes. Apply is
    /// off for them.
    var applyingZoneIDs: Set<UUID> = []
    /// The failures of the applies that ended, while their alert waits. It
    /// shows once no sheet and no other alert is open, because a sheet over
    /// the root would hide it.
    var waitingFailures = ApplyResult.noFailure

    /// A root with `update` and `chosenHomeID`, whose dashboard, if it has
    /// one, starts with every zone collapsed, no presets menu and no star.
    /// The applet starts with no update, so its dashboards, with their
    /// presets and stars, come from the reducer.
    init(
      databaseStatus: ComfortZoneDatabaseStatus,
      update: HomesUpdate? = nil,
      chosenHomeID: UUID? = nil
    ) {
      self.databaseStatus = databaseStatus
      self.update = update
      self.chosenHomeID = chosenHomeID
      self.dashboard = chosenHome.map { DashboardFeature.State(home: $0) }
    }

    /// The home of ``chosenHomeID`` in the newest update, if it has it.
    var chosenHome: Home? {
      homes.first { $0.id == chosenHomeID }
    }

    /// The homes of the newest update, in HomeKit's order.
    var homes: [Home] {
      update?.homes ?? []
    }

    var content: Content {
      guard let update else { return .loading }
      guard update.access == .authorized else { return .noAccess }
      guard let home = chosenHome else { return .noHomes }
      return .dashboard(home)
    }
  }

  enum Action: ViewAction {
    case alert(PresentationAction<Alert>)
    /// The apply to the zone ended.
    case applyFinished(zoneID: UUID, ApplyResult)
    case dashboard(DashboardFeature.Action)
    /// HomeKit gave the homes again.
    case homesUpdated(HomesUpdate)
    case managePresets(PresentationAction<ManagePresetsFeature.Action>)
    /// A link opened Comfort Zone at `route`.
    case open(ComfortZoneRoute)
    case sync(Sync)
    case view(View)

    /// The buttons of the alerts. OK only closes the alert.
    enum Alert: Equatable {}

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
      /// The user chose a home in the home menu.
      case homeChosen(UUID?)
      case openSettingsButtonTapped
      /// The root appeared. Comfort Zone reads the homes, syncs once, and
      /// watches the engine while it shows.
      case task
    }
  }

  enum CancelID: Hashable {
    /// The reading of HomeKit's homes.
    case homes
    /// The apply to a zone, by the zone's id. No action cancels it: only
    /// closing the applet ends it.
    case apply(UUID)
  }

  @Dependency(\.appletContext) var appletContext
  @Dependency(\.appletLogger) var logger
  @Dependency(\.comfortZoneSync) var comfortZoneSync
  @Dependency(\.homeKit) var homeKit
  @Dependency(\.keyValueStore) var keyValueStore
  @Dependency(\.locale) var locale

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .alert:
        return .none

      case .applyFinished(let zoneID, let result):
        state.applyingZoneIDs.remove(zoneID)
        let applyingZoneIDs = state.applyingZoneIDs
        state.dashboard?.setApplyingZoneIDs(applyingZoneIDs)
        state.waitingFailures = state.waitingFailures.merging(result)
        return .none

      case .dashboard(.delegate(.apply(let zoneID, let rooms))):
        guard !state.applyingZoneIDs.contains(zoneID) else { return .none }
        state.applyingZoneIDs.insert(zoneID)
        let applyingZoneIDs = state.applyingZoneIDs
        state.dashboard?.setApplyingZoneIDs(applyingZoneIDs)
        return apply(rooms, to: zoneID)

      case .dashboard(.delegate(.managePresets)):
        return openManagePresets(&state)

      case .dashboard:
        return .none

      case .managePresets:
        return .none

      case .homesUpdated(let update):
        state.update = update
        let chosen = HomeSelection.chosenHomeID(
          in: update.homes,
          current: state.chosenHomeID,
          lastUsed: { keyValueStore.value(forKey: HomeSelection.key, default: HomeSelection?.none)?.homeID }
        )
        choose(chosen, in: &state)
        return showChosenHome(&state)

      case .open(.root):
        // The root link keeps what is open, such as the chosen home and a sheet.
        return .none

      case .open(.presets):
        return openManagePresets(&state)

      case .sync(.finished(let status)):
        state.sync.lastSync = status
        return reportSyncStatus(&state)

      case .sync(.quotaExceededChanged(let isQuotaExceeded)):
        state.sync.isQuotaExceeded = isQuotaExceeded
        return reportSyncStatus(&state)

      case .sync(.synchronizingChanged(let isSynchronizing)):
        state.sync.isSynchronizing = isSynchronizing
        return reportSyncStatus(&state)

      case .view(.homeChosen(let id)):
        guard let id, state.homes.contains(where: { $0.id == id }) else { return .none }
        choose(id, in: &state)
        return showChosenHome(&state)

      case .view(.openSettingsButtonTapped):
        return .run { [appletContext] _ in
          await appletContext.openAppSettings()
        }

      case .view(.task):
        return .merge(readHomes(), startSync(&state))
      }
    }
    .ifLet(\.dashboard, action: \.dashboard) {
      DashboardFeature()
    }
    .ifLet(\.$alert, action: \.alert)
    .ifLet(\.$managePresets, action: \.managePresets) {
      ManagePresetsFeature()
    }
    Reduce { state, _ in
      var effect = Effect<Action>.none
      if state.managePresetsWaitsForAlert, state.alert == nil {
        effect = openManagePresets(&state)
      }
      showWaitingFailures(&state)
      return effect
    }
  }

  /// Opens Manage Presets over the root, in any state of the root. It closes
  /// the dashboard's sheets, because the root's sheet cannot show over them.
  /// An apply keeps running. While the alert that names the accessories
  /// that did not change shows, Manage Presets waits for it to close.
  ///
  /// The dashboard closes its sheets itself, with a dismiss, so that its
  /// `ifLet` cancels every effect of them, such as a watch or the Saved timer.
  private func openManagePresets(_ state: inout State) -> Effect<Action> {
    guard state.managePresets == nil else { return .none }
    guard state.alert == nil else {
      state.managePresetsWaitsForAlert = true
      return .none
    }
    state.managePresetsWaitsForAlert = false
    state.managePresets = ManagePresetsFeature.State(
      // Made here, in the store's dependencies, so it reads `\.defaultDatabase`
      // of Comfort Zone's scope. Nothing reads the file when it did not open.
      presets: state.databaseStatus == .open ? FetchAll(Preset.listed) : nil,
      locale: locale
    )
    guard state.dashboard?.destination != nil else { return .none }
    return .send(.dashboard(.destination(.dismiss)))
  }

  /// Shows the alert that names the accessories that did not change, once no
  /// sheet and no other alert is open. It runs after every action, so it
  /// also sees a sheet or an alert that the action closed.
  private func showWaitingFailures(_ state: inout State) {
    guard
      !state.waitingFailures.failed.isEmpty, state.alert == nil, state.managePresets == nil,
      state.dashboard?.destination == nil
    else { return }
    state.alert = .accessoriesDidNotChange(
      names: state.waitingFailures.failed.formatted(.list(type: .and).locale(locale))
    )
    state.waitingFailures = .noFailure
  }

  /// Runs the writes of `rooms` for the zone `zoneID`. It is the root's own
  /// effect, not the dashboard's, so closing a sheet, choosing another home or
  /// an update of the home does not cancel it.
  private func apply(_ rooms: [RoomWrites], to zoneID: UUID) -> Effect<Action> {
    .run { send in
      let result = await ZoneWriteRunner().run(rooms)
      await send(.applyFinished(zoneID: zoneID, result))
    }
    .cancellable(id: CancelID.apply(zoneID))
  }

  /// Keeps the dashboard on the chosen home. Another home gets a new
  /// dashboard with the expanded zones of `expandedZones.v1`, and `ifLet`
  /// stops the watches of the old one. A new version of the same home goes to
  /// the dashboard, which watches again what changed.
  private func showChosenHome(_ state: inout State) -> Effect<Action> {
    guard let home = state.chosenHome else {
      state.dashboard = nil
      return .none
    }
    guard let dashboard = state.dashboard, dashboard.id == home.id else {
      state.dashboard = DashboardFeature.State(
        home: home,
        expandedZoneIDs: ExpandedZones.load(from: keyValueStore),
        applyingZoneIDs: state.applyingZoneIDs,
        // Made here, in the store's dependencies, so it reads `\.defaultDatabase`
        // of Comfort Zone's scope. Nothing reads the file when it did not open.
        presets: state.databaseStatus == .open ? FetchAll(Preset.listed) : nil,
        favorites: state.databaseStatus == .open ? FetchAll(FavoriteZone.live) : nil
      )
      return .none
    }
    guard dashboard.home != home else { return .none }
    return .send(.dashboard(.homeUpdated(home)))
  }

  /// Reads HomeKit's homes until the root goes. Nothing reads them earlier,
  /// so launching Orchard never asks for the Home permission.
  private func readHomes() -> Effect<Action> {
    .run { [homeKit] send in
      for await update in homeKit.homes() {
        await send(.homesUpdated(update))
      }
    }
    .cancellable(id: CancelID.homes, cancelInFlight: true)
  }

  /// Shows the home `id`, and saves it as `selection.v1` when it changed.
  /// No home saves nothing, so the last used home opens when one comes back.
  ///
  /// The save is a fast write to the applet's own suite. It runs here, not in
  /// an effect, so two quick choices are saved in the order that they happened.
  private func choose(_ id: UUID?, in state: inout State) {
    guard id != state.chosenHomeID else { return }
    state.chosenHomeID = id
    guard let id else { return }
    do {
      try keyValueStore.set(HomeSelection(homeID: id), forKey: HomeSelection.key)
    } catch {
      logger.error("Could not save the chosen home: \(String(describing: error), privacy: .public)")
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
