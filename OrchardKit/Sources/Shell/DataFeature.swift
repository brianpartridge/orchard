import AppletKit
import ComposableArchitecture
import Foundation
@_spi(AppletHost) import Platform
import os

/// Settings, Data: when an applet syncs, the iCloud account and the sync
/// status of each applet that syncs, then every applet's sandbox with its
/// size, its export, and the move aside of its data, then every quarantine
/// entry, with its export.
///
/// The iCloud rows follow the account and the statuses that the applets
/// report while the screen shows. They come from CloudKit and the shell's
/// suite, so they prepare no applet either. The info sheet has no iCloud rows.
///
/// The list has each applet of this build, also a hidden one, and each
/// sandbox whose applet is not in this build, as retired. It reads only names
/// and sizes, so it opens no file in a sandbox and prepares no applet. A
/// quarantine entry can be exported, never removed.
@Reducer struct DataFeature {
  @ObservableState struct State: Equatable {
    /// The one applet that the lists show, as on its info sheet, or `nil` for
    /// every sandbox and every quarantine entry, as on the Data screen.
    var applet: AppletID?
    var rows: IdentifiedArrayOf<DataRow> = []
    var entries: IdentifiedArrayOf<QuarantineRow> = []
    /// Whether the last load could not list the quarantine. Its entries are
    /// then unknown, not missing, and the lines of an earlier load stay.
    var quarantineIsUnreadable = false
    /// The number of loads started. Each new load cancels the one before it;
    /// this number is the backstop behind that cancellation. `rowsLoaded`
    /// drops the lists of an older load, so one that ends late cannot bring
    /// back data that moved aside, and a test can show it without timing.
    var loads = 0
    /// The iCloud account and each applet that syncs, or `nil` before they
    /// are read, when no applet syncs, and when ``applet`` is set.
    var iCloud: ICloudSection?
    @Presents var alert: AlertState<Action.Alert>?
  }

  enum Action: ViewAction {
    /// The account's status, read when the screen appears or after the
    /// account changed.
    case accountStatusRead(CloudAccountStatus)
    case alert(PresentationAction<Alert>)
    case entryExportFailed(QuarantineRow.ID, ExportFailure)
    case entryExportFinished(QuarantineRow.ID, URL)
    case exportFailed(AppletID, ExportFailure)
    case exportFinished(AppletID, URL)
    /// The applets that sync, with the account's first status and the
    /// statuses that the applets reported, by raw id.
    case iCloudRead([SyncingApplet], account: CloudAccountStatus, reported: [String: AppletSyncStatus])
    case movedAside(AppletID)
    case moveAsideFailed(AppletID, MoveAsideFailure)
    /// The lists of load number `load`. `entries` is `nil` when the
    /// quarantine could not be listed.
    case rowsLoaded([DataRow], entries: [QuarantineRow]?, load: Int)
    /// The statuses that the applets reported, by raw id.
    case syncStatusesChanged([String: AppletSyncStatus])
    case view(View)

    @CasePathable
    enum Alert: Equatable {
      case moveAsideConfirmed(AppletID)
    }

    @CasePathable
    enum View: Equatable {
      case exportEntryTapped(QuarantineRow.ID)
      case exportTapped(AppletID)
      case moveAsideTapped(AppletID)
      case task
    }
  }

  enum CancelID { case load }

  /// What `reason.json` says about a move aside that Brian asked for: from
  /// the Data screen when `applet` is `nil`, or else from the applet's info.
  static func moveAsideReason(applet: AppletID?) -> String {
    applet == nil ? "Moved aside in Settings." : "Moved aside in the applet info."
  }

  @Dependency(\.appletHost) var host
  @Dependency(\.appletLogger) var logger
  @Dependency(\.cloudAccount) var cloudAccount
  @Dependency(\.storageRoots) var roots

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .accountStatusRead(let account):
        state.iCloud?.account = account
        return .none

      case .alert(.presented(.moveAsideConfirmed(let id))):
        guard let row = state.rows[id: id], row.canMoveAside else { return .none }
        state.rows[id: id]?.isMovingAside = true
        return moveAside(id, reason: Self.moveAsideReason(applet: state.applet))

      case .alert:
        return .none

      case .entryExportFailed(let id, let failure):
        state.entries[id: id]?.export = .none
        state.alert = failure.alert
        return .none

      case .entryExportFinished(let id, let archive):
        state.entries[id: id]?.export = .ready(archive)
        return .none

      case .exportFailed(let id, let failure):
        state.rows[id: id]?.export = .none
        state.alert = failure.alert
        return .none

      case .exportFinished(let id, let archive):
        state.rows[id: id]?.export = .ready(archive)
        return .none

      case .iCloudRead(let applets, let account, let reported):
        state.iCloud = ICloudSection(
          account: account,
          applets: IdentifiedArray(uniqueElements: applets),
          reported: reported
        )
        return .none

      case .movedAside(let id):
        state.rows[id: id]?.isMovingAside = false
        return load(&state)

      case .moveAsideFailed(let id, let failure):
        state.rows[id: id]?.isMovingAside = false
        state.alert = failure.alert
        return .none

      case .rowsLoaded(let rows, let entries, let load):
        guard load == state.loads else { return .none }
        // An export or a move aside that runs, or a zip that is ready, stays
        // on its line when the lists load again.
        state.rows = IdentifiedArray(
          uniqueElements: rows.map { [old = state.rows] row in
            var row = row
            if let previous = old[id: row.id] {
              row.export = previous.export
              row.isMovingAside = previous.isMovingAside
            }
            return row
          }
        )
        // When the quarantine cannot be listed, the lines it had stay, so an
        // export that runs on one can still finish.
        state.quarantineIsUnreadable = entries == nil
        guard let entries else { return .none }
        state.entries = IdentifiedArray(
          uniqueElements: entries.map { [old = state.entries] entry in
            var entry = entry
            if let previous = old[id: entry.id] {
              entry.export = previous.export
            }
            return entry
          }
        )
        return .none

      case .syncStatusesChanged(let statuses):
        state.iCloud?.reported = statuses
        return .none

      case .view(.exportEntryTapped(let id)):
        guard let row = state.entries[id: id], row.export != .exporting else { return .none }
        state.entries[id: id]?.export = .exporting
        return exportEntry(row.entry)

      case .view(.exportTapped(let id)):
        guard let row = state.rows[id: id], row.canExport else { return .none }
        state.rows[id: id]?.export = .exporting
        return export(id)

      case .view(.moveAsideTapped(let id)):
        guard let row = state.rows[id: id], row.canMoveAside else { return .none }
        state.alert = Self.moveAsideAlert(for: row)
        return .none

      case .view(.task):
        // Only the Data screen shows the iCloud rows.
        guard state.applet == nil else { return load(&state) }
        // The iCloud rows start after the first lists, in the same effect, so
        // the screen and a test see one order. A later load does not cancel
        // these first lists, so `rowsLoaded` drops them when they end late.
        state.loads += 1
        return .run { [host, load = state.loads] send in
          let syncing = await host.manifests.filter(\.syncsWithICloud)
          await send(await lists(applet: nil, load: load))
          guard !syncing.isEmpty else { return }
          await watchICloud(syncing, send: send)
        }
      }
    }
    .ifLet(\.$alert, action: \.alert)
  }

  /// Asks before the data of `row` moves aside.
  static func moveAsideAlert(for row: DataRow) -> AlertState<Action.Alert> {
    let name = row.displayName.map { String(localized: $0) } ?? row.id.rawValue
    return AlertState {
      TextState("Move the data of \(name) aside?", bundle: .module)
    } actions: {
      ButtonState(role: .destructive, action: .moveAsideConfirmed(row.id)) {
        TextState("Move Data Aside", bundle: .module)
      }
      ButtonState(role: .cancel) {
        TextState("Cancel", bundle: .module)
      }
    } message: {
      if let note = row.cloudCopyNote {
        TextState(
          "All of its data and settings move to the quarantine in Settings, Data, where you can still export them. This resets only the copy on this device, and \(name) starts empty. \(String(localized: note))",
          bundle: .module
        )
      } else {
        TextState(
          "All of its data and settings move to the quarantine in Settings, Data, where you can still export them. \(name) then starts empty.",
          bundle: .module
        )
      }
    }
  }

  /// Reads the account and the statuses of `applets`, the applets that sync,
  /// then follows both while the screen shows. It reads only the shell's
  /// suite and CloudKit, so it prepares no applet and opens no file in a
  /// sandbox.
  private func watchICloud(_ applets: [AppletManifest], send: Send<Action>) async {
    // The account is the same for each container.
    guard let container = applets.first?.cloudContainers.first else { return }
    // Both start before the first read, so no change between is lost.
    let accountChanges = cloudAccount.changes()
    var statuses = host.syncStatuses.changes().makeAsyncIterator()
    // The first element of the statuses is the statuses now.
    let reported = await statuses.next() ?? [:]
    let account = await cloudAccount.status(container)
    await send(.iCloudRead(applets.map(SyncingApplet.init), account: account, reported: reported))
    await withTaskGroup { [cloudAccount] group in
      group.addTask {
        for await _ in accountChanges {
          await send(.accountStatusRead(await cloudAccount.status(container)))
        }
      }
      while let changed = await statuses.next() {
        await send(.syncStatusesChanged(changed))
      }
      group.cancelAll()
    }
  }

  /// Starts a new load, which reads the sandboxes and the quarantine entries,
  /// only of ``State/applet`` when it is set. It cancels the load before it,
  /// so only the lists of the newest load show.
  private func load(_ state: inout State) -> Effect<Action> {
    state.loads += 1
    return .run { [applet = state.applet, load = state.loads] send in
      await send(await lists(applet: applet, load: load))
    }
    .cancellable(id: CancelID.load, cancelInFlight: true)
  }

  /// Reads the sandboxes and the quarantine entries, only of `applet` when it
  /// is set, as the lists of load number `load`.
  private func lists(applet: AppletID?, load: Int) async -> Action {
    let manifests = await host.manifests
    let sandboxes: [SandboxSize]?
    do {
      sandboxes = try DataInventory(roots: roots).sandboxes()
    } catch {
      logger.error("Could not list the sandboxes: \(String(describing: error), privacy: .public)")
      sandboxes = nil
    }
    let entries: [QuarantineEntry]?
    do {
      entries = try QuarantineInventory(roots: roots).entries()
    } catch {
      logger.error("Could not list the quarantine: \(String(describing: error), privacy: .public)")
      entries = nil
    }
    let rows = DataRow.rows(manifests: manifests, sandboxes: sandboxes)
    let quarantineRows = entries.map { QuarantineRow.rows(manifests: manifests, entries: $0) }
    return .rowsLoaded(
      rows.filter { applet == nil || $0.id == applet },
      entries: quarantineRows.map { $0.filter { applet == nil || $0.entry.applet == applet } },
      load: load
    )
  }

  /// Resets the applet `id`, so that nothing of it writes, and moves its data
  /// aside in the same main-actor turn, with `reason` in its `reason.json`.
  /// Then cancels its notifications.
  private func moveAside(_ id: AppletID, reason: String) -> Effect<Action> {
    .run { [host, logger] send in
      let mover = AppletDataMover()
      do {
        _ = try await MainActor.run {
          try host.reset(id)
          return try mover.moveAside(id, reason: reason)
        }
      } catch AppletHostError.busy {
        await send(.moveAsideFailed(id, .busy))
        return
      } catch QuarantineError.nothingToMove {
        await send(.moveAsideFailed(id, .noData))
        return
      } catch {
        logger.error(
          "Could not move the data of \(id.rawValue, privacy: .public) aside: \(String(describing: error), privacy: .public)"
        )
        await send(.moveAsideFailed(id, .failed))
        return
      }
      await mover.cancelNotifications(of: id)
      await send(.movedAside(id))
    }
  }

  /// Resets the applet `id`, so that nothing of it writes, and copies its
  /// sandbox in the same main-actor turn. Then zips the copy.
  private func export(_ id: AppletID) -> Effect<Action> {
    .run { [host, logger, roots] send in
      let exporter = SandboxExporter(roots: roots)
      let copy: SandboxCopy
      do {
        copy = try await MainActor.run {
          try host.reset(id)
          return try exporter.copySandbox(of: id)
        }
      } catch AppletHostError.busy {
        await send(.exportFailed(id, .busy))
        return
      } catch SandboxExportError.nothingToExport {
        await send(.exportFailed(id, .noData))
        return
      } catch {
        logger.error(
          "Could not copy the sandbox of \(id.rawValue, privacy: .public): \(String(describing: error), privacy: .public)"
        )
        await send(.exportFailed(id, .failed))
        return
      }
      do {
        await send(.exportFinished(id, try exporter.archive(copy)))
      } catch {
        logger.error(
          "Could not zip the sandbox of \(id.rawValue, privacy: .public): \(String(describing: error), privacy: .public)"
        )
        await send(.exportFailed(id, .failed))
      }
    }
  }

  /// Copies the quarantine entry `entry` and zips the copy. Nothing writes to
  /// an entry, so no applet needs a reset.
  private func exportEntry(_ entry: QuarantineEntry) -> Effect<Action> {
    .run { [logger, roots] send in
      let exporter = SandboxExporter(roots: roots)
      do {
        let copy = try exporter.copyEntry(entry)
        await send(.entryExportFinished(entry.id, try exporter.archive(copy)))
      } catch SandboxExportError.nothingToExport {
        await send(.entryExportFailed(entry.id, .noData))
      } catch {
        logger.error(
          "Could not export the quarantine entry \(entry.id, privacy: .public): \(String(describing: error), privacy: .public)"
        )
        await send(.entryExportFailed(entry.id, .failed))
      }
    }
  }
}

/// One line of the Data screen: an applet or a retired sandbox.
struct DataRow: Equatable, Identifiable, Sendable {
  var id: AppletID
  /// The applet's name, or `nil` when this build has no applet with this id.
  var displayName: LocalizedStringResource?
  var symbol: String?
  var isHidden = false
  /// What comes back from iCloud after a move aside, when the applet syncs.
  var cloudCopyNote: LocalizedStringResource?
  var size: Size = .noData
  var export: Export = .none
  var isMovingAside = false

  /// Whether this build has no applet with this id.
  var isRetired: Bool { displayName == nil }

  /// Whether Export can start: the applet may have data, and nothing runs on it.
  var canExport: Bool {
    size != .noData && export != .exporting && !isMovingAside
  }

  /// Whether Move Data Aside can start: the applet may have data, and nothing
  /// runs on it. These are the same rules as for Export, on purpose: only one
  /// of the two may run on a sandbox at a time.
  var canMoveAside: Bool { canExport }

  enum Size: Equatable, Sendable {
    /// The applet has no sandbox.
    case noData
    /// The sum of the sizes of the sandbox's files.
    case bytes(Int64)
    /// The sandbox, or the list of sandboxes, could not be read.
    case unknown
  }

  enum Export: Equatable, Sendable {
    case none
    case exporting
    /// The zip, ready to share.
    case ready(URL)
  }

  /// Each applet in the registry's order, then each retired sandbox by id.
  /// With no `sandboxes`, because they could not be listed, each applet's
  /// size is unknown.
  static func rows(manifests: [AppletManifest], sandboxes: [SandboxSize]?) -> [DataRow] {
    let sizes = Dictionary(uniqueKeysWithValues: (sandboxes ?? []).map { ($0.id, Size($0.byteCount)) })
    let known = Set(manifests.map(\.id))
    let applets = manifests.map { manifest in
      DataRow(
        id: manifest.id,
        displayName: manifest.displayName,
        symbol: manifest.symbol,
        isHidden: manifest.visibility == .hidden,
        cloudCopyNote: manifest.syncsWithICloud ? manifest.cloudCopyNote : nil,
        size: sandboxes == nil ? .unknown : sizes[manifest.id] ?? .noData
      )
    }
    let retired = (sandboxes ?? []).filter { !known.contains($0.id) }.map { sandbox in
      DataRow(id: sandbox.id, size: Size(sandbox.byteCount))
    }
    return applets + retired
  }
}

extension DataRow.Size {
  /// The size of a sandbox that exists: unknown when it could not be read.
  init(_ byteCount: Int64?) {
    self = byteCount.map(Self.bytes) ?? .unknown
  }
}

/// The iCloud section of the Data screen: the account, and a line for each
/// applet that syncs.
struct ICloudSection: Equatable, Sendable {
  var account: CloudAccountStatus
  /// Each applet that syncs, in the registry's order.
  var applets: IdentifiedArrayOf<SyncingApplet>
  /// The newest status that each applet reported, by raw id. An applet that
  /// never reported has none.
  var reported: [String: AppletSyncStatus] = [:]

  /// Each applet's line, with what it shows now.
  var rows: [SyncRow] {
    applets.map { applet in
      SyncRow(
        id: applet.id,
        displayName: applet.displayName,
        symbol: applet.symbol,
        status: SyncRow.Status(reported: reported[applet.id.rawValue], account: account)
      )
    }
  }
}

/// An applet that syncs, as the iCloud section names it.
struct SyncingApplet: Equatable, Identifiable, Sendable {
  var id: AppletID
  var displayName: LocalizedStringResource
  var symbol: String

  init(id: AppletID, displayName: LocalizedStringResource, symbol: String) {
    self.id = id
    self.displayName = displayName
    self.symbol = symbol
  }

  init(_ manifest: AppletManifest) {
    self.init(id: manifest.id, displayName: manifest.displayName, symbol: manifest.symbol)
  }
}

/// One applet's line in the iCloud section.
struct SyncRow: Equatable, Identifiable, Sendable {
  var id: AppletID
  var displayName: LocalizedStringResource
  var symbol: String
  var status: Status

  /// What the line says.
  enum Status: Equatable, Sendable {
    case waitingForICloud
    case syncing
    case notSyncedYet
    case upToDate
    case failed(SyncProblem)

    /// The first rule that matches: with no available account, Waiting for
    /// iCloud, whatever the applet said last, so nothing shows an error. Then
    /// Syncing, which the shell never saves, so only an applet that reported
    /// it in this process shows it. Then Not synced yet, for an applet that
    /// never reported. Otherwise the status that it reported last.
    init(reported: AppletSyncStatus?, account: CloudAccountStatus) {
      guard account == .available else {
        self = .waitingForICloud
        return
      }
      guard let reported else {
        self = .notSyncedYet
        return
      }
      switch reported.resolved {
      case .upToDate: self = .upToDate
      case .syncing: self = .syncing
      case .failed(let problem): self = .failed(problem)
      case .waitingForICloud, .unknown: self = .waitingForICloud
      }
    }
  }
}

/// One line of the quarantine on the Data screen: one move aside.
struct QuarantineRow: Equatable, Identifiable, Sendable {
  var entry: QuarantineEntry
  /// The applet's name, or `nil` when this build has no applet with this id.
  var displayName: LocalizedStringResource?
  var symbol: String?
  var export: DataRow.Export = .none

  var id: QuarantineEntry.ID { entry.id }
  var movedAt: Date? { entry.movedAt }
  /// Why the data moved, or `nil` when `reason.json` cannot be read.
  var reason: String? { entry.record?.reason }
  /// The path inside the sandbox of the one item that moved, or `nil` when
  /// the whole sandbox moved.
  var item: String? { entry.record?.item }
  var size: DataRow.Size { DataRow.Size(entry.byteCount) }

  /// Each entry in the order of `entries`, with its applet's name when this
  /// build has the applet.
  static func rows(manifests: [AppletManifest], entries: [QuarantineEntry]) -> [QuarantineRow] {
    let manifests = Dictionary(manifests.map { ($0.id, $0) }) { first, _ in first }
    return entries.map { entry in
      QuarantineRow(
        entry: entry,
        displayName: manifests[entry.applet]?.displayName,
        symbol: manifests[entry.applet]?.symbol
      )
    }
  }
}

/// Why an export gave no zip.
enum ExportFailure: Equatable, Sendable {
  /// Background work of the applet still runs. Nothing changed.
  case busy
  /// The copy or the zip failed. The sandbox did not change.
  case failed
  /// The applet has no sandbox, which the screen did not know when the list
  /// could not be read, or the quarantine entry is gone.
  case noData

  var alert: AlertState<DataFeature.Action.Alert> {
    switch self {
    case .busy:
      AlertState {
        TextState("Could not export", bundle: .module)
      } message: {
        TextState(
          "The applet is working in the background. Try again in a moment.",
          bundle: .module
        )
      }
    case .failed:
      AlertState {
        TextState("Could not export", bundle: .module)
      } message: {
        TextState("Nothing was changed. The data is still in Orchard.", bundle: .module)
      }
    case .noData:
      AlertState {
        TextState("Could not export", bundle: .module)
      } message: {
        TextState("This applet has no data to export.", bundle: .module)
      }
    }
  }
}

/// Why the data did not move aside. In each case the data and the settings
/// are where they were.
enum MoveAsideFailure: Equatable, Sendable {
  /// Background work of the applet still runs.
  case busy
  /// The move failed.
  case failed
  /// The applet has no sandbox, which the screen did not know when the list
  /// could not be read.
  case noData

  var alert: AlertState<DataFeature.Action.Alert> {
    switch self {
    case .busy:
      AlertState {
        TextState("Could not move the data aside", bundle: .module)
      } message: {
        TextState(
          "The applet is working in the background. Try again in a moment.",
          bundle: .module
        )
      }
    case .failed:
      AlertState {
        TextState("Could not move the data aside", bundle: .module)
      } message: {
        TextState("Nothing was moved. The data is still where it was.", bundle: .module)
      }
    case .noData:
      AlertState {
        TextState("Could not move the data aside", bundle: .module)
      } message: {
        TextState("This applet has no data to move aside.", bundle: .module)
      }
    }
  }
}
