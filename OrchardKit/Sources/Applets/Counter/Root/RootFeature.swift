import AppletKit
import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import os

/// The list of counters, with their buttons, the sheet that adds or renames
/// one, and what each link does.
@Reducer struct RootFeature {
  @ObservableState struct State: Equatable {
    /// Whether Counter's database opened. When it did not, the screen says that the data is safe.
    var databaseStatus: CounterDatabaseStatus
    /// Every counter that is not deleted, in position order. It follows the database.
    @ObservationStateIgnored @FetchAll var counters: [Counter]
    /// The counter that a link named. The list scrolls to it, then clears it.
    var scrollTarget: Counter.ID?
    /// The sheet that adds or renames a counter.
    @Presents var edit: EditFeature.State?
    /// Recently Deleted, pushed from the trash button.
    @Presents var recentlyDeleted: RecentlyDeletedFeature.State?
    /// What Counter knows about its sync, for the status it reports.
    var sync = CounterSyncState()

    init(databaseStatus: CounterDatabaseStatus) {
      self.databaseStatus = databaseStatus
      // Nothing reads the file when it did not open.
      _counters =
        databaseStatus == .open
        ? FetchAll(Counter.listed)
        : FetchAll(wrappedValue: [])
    }
  }

  enum Action: ViewAction {
    case edit(PresentationAction<EditFeature.Action>)
    /// A link named this counter, and it is in the list.
    case linkedCounterFound(Counter.ID)
    /// A link opened Counter at `route`.
    case open(CounterRoute)
    case recentlyDeleted(PresentationAction<RecentlyDeletedFeature.Action>)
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
      case addButtonTapped
      case decrementButtonTapped(Counter.ID)
      /// The delete action of a row. The counter moves to Recently Deleted.
      case deleteButtonTapped(Counter.ID)
      case incrementButtonTapped(Counter.ID)
      /// A drag moved the rows at `offsets` of ``State/counters`` to `destination`,
      /// as `onMove(perform:)` gives them.
      case moved(IndexSet, to: Int)
      /// The trash button opens Recently Deleted.
      case recentlyDeletedButtonTapped
      /// The list scrolled to ``State/scrollTarget``.
      case scrolledToTarget
      /// The list appeared. Counter syncs once, and watches the engine while it shows.
      case task
      /// A tap on a counter's title renames it.
      case titleTapped(Counter.ID)
    }
  }

  @Dependency(\.appletContext) var appletContext
  @Dependency(\.appletLogger) var logger
  @Dependency(\.counterSync) var counterSync
  @Dependency(\.date.now) var now
  @Dependency(\.defaultDatabase) var database
  @Dependency(\.uuid) var uuid

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .edit:
        return .none

      case .linkedCounterFound(let id):
        state.scrollTarget = id
        return .none

      case .open(let route):
        // The screen says that the data is safe, and nothing touches the file.
        guard state.databaseStatus == .open else { return .none }
        return follow(route, state: &state)

      case .recentlyDeleted:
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

      case .view(.addButtonTapped):
        state.edit = EditFeature.State()
        return .none

      case .view(.decrementButtonTapped(let id)):
        return step(id, by: -1)

      case .view(.deleteButtonTapped(let id)):
        let now = now
        return .run { [database] _ in
          try await database.write { db in
            try Counter.softDelete(id, now: now, in: db)
          }
        } catch: { [logger] error, _ in
          logger.error("Could not delete a counter: \(String(describing: error), privacy: .public)")
        }

      case .view(.incrementButtonTapped(let id)):
        return step(id, by: 1)

      case .view(.moved(let offsets, let destination)):
        return move(offsets, to: destination, in: state.counters)

      case .view(.recentlyDeletedButtonTapped):
        // Nothing reads the file when it did not open.
        guard state.databaseStatus == .open else { return .none }
        state.recentlyDeleted = RecentlyDeletedFeature.State()
        return .none

      case .view(.scrolledToTarget):
        state.scrollTarget = nil
        return .none

      case .view(.titleTapped(let id)):
        guard let counter = state.counters.first(where: { $0.id == id }) else { return .none }
        state.edit = EditFeature.State(renaming: counter)
        return .none
      }
    }
    .ifLet(\.$edit, action: \.edit) {
      EditFeature()
    }
    .ifLet(\.$recentlyDeleted, action: \.recentlyDeleted) {
      RecentlyDeletedFeature()
    }
  }

  /// Reports the status that a database or an engine that is not there gives.
  /// With an engine, it syncs once and watches the engine until the list goes
  /// or the engine stops. With the database open, a build without CloudKit
  /// reports nothing.
  private func startSync(_ state: inout State) -> Effect<Action> {
    guard state.databaseStatus == .open else {
      state.sync.problem = .dataUnavailable
      return reportSyncStatus(&state)
    }
    switch counterSync.engineStatus() {
    case .off:
      return .none
    case .failedToStart:
      state.sync.problem = .couldNotStart
      return reportSyncStatus(&state)
    case .created:
      return .merge(
        .run { [counterSync] send in
          for await isSynchronizing in counterSync.isSynchronizing() {
            await send(.sync(.synchronizingChanged(isSynchronizing)))
          }
        },
        .run { [counterSync] send in
          for await isQuotaExceeded in counterSync.isQuotaExceeded() {
            await send(.sync(.quotaExceededChanged(isQuotaExceeded)))
          }
        },
        .run { [counterSync, logger] send in
          do {
            try await counterSync.syncChanges()
            await send(.sync(.finished(.upToDate)))
          } catch is CancellationError {
            // The list went, or the engine stopped. Nothing to report.
          } catch {
            logger.error("Could not sync: \(String(describing: error), privacy: .public)")
            await send(.sync(.finished(.afterSync(failingWith: error))))
          }
        }
      )
    }
  }

  /// Gives the shell the status from ``CounterSyncState/status``, when it changed.
  private func reportSyncStatus(_ state: inout State) -> Effect<Action> {
    guard let status = state.sync.status, status != state.sync.reported else { return .none }
    state.sync.reported = status
    state.sync.reportCount += 1
    let number = state.sync.reportCount
    return .run { [appletContext, reports = state.sync.reports] _ in
      reports.report(status, number: number, to: appletContext.setSyncStatus)
    }
  }

  /// Gives each moved counter a position between its new neighbours, in one
  /// transaction. A move that leaves the order as it was writes nothing.
  private func move(_ offsets: IndexSet, to destination: Int, in counters: [Counter]) -> Effect<Action> {
    let before = counters.map(\.id)
    var after = before
    after.move(fromOffsets: offsets, toOffset: destination)
    guard after != before else { return .none }
    let moved = Set(offsets.map { before[$0] })
    // Moved rows go in their new order, so each one's upper neighbour already
    // has its new place. Its lower neighbour is the next row that stays put.
    let steps = after.indices.filter { moved.contains(after[$0]) }.map { index in
      (
        id: after[index],
        previous: index > after.startIndex ? after[index - 1] : nil,
        next: after[(index + 1)...].first { !moved.contains($0) }
      )
    }
    let now = now
    return .run { [database] _ in
      try await database.write { db in
        for step in steps {
          try Counter.move(step.id, after: step.previous, before: step.next, now: now, in: db)
        }
      }
    } catch: { [logger] error, _ in
      logger.error("Could not move a counter: \(String(describing: error), privacy: .public)")
    }
  }

  /// Does what `route` asks. Each write is one transaction.
  private func follow(_ route: CounterRoute, state: inout State) -> Effect<Action> {
    switch route {
    case .root:
      return .none

    case .new(title: nil):
      state.edit = EditFeature.State()
      return .none

    case .new(let title?):
      let id = uuid()
      let now = now
      return .run { [database] _ in
        try await database.write { db in
          try Counter.add(id: id, title: title, now: now, in: db)
        }
      } catch: { [logger] error, _ in
        logger.error("Could not follow a link: \(String(describing: error), privacy: .public)")
      }

    case .counter(let id):
      return .run { [appletContext, database] send in
        if try await database.read({ db in try Counter.isListed(id, in: db) }) {
          await send(.linkedCounterFound(id))
        } else {
          appletContext.reportUnrecognizedLink()
        }
      } catch: { [logger] error, _ in
        logger.error("Could not follow a link: \(String(describing: error), privacy: .public)")
      }

    case .increment(let id):
      return step(id, by: 1, reportingUnlisted: true)

    case .decrement(let id):
      return step(id, by: -1, reportingUnlisted: true)
    }
  }

  /// Changes the count of the counter `id` by `step` in one transaction. At the
  /// largest or the smallest number, nothing changes.
  ///
  /// - Parameter reportingUnlisted: Whether the shell shows "Link not
  ///   recognized" when the counter is not in the list. A link sets it. A
  ///   button does not, because its counter was in the list a moment ago.
  private func step(_ id: Counter.ID, by step: Int, reportingUnlisted: Bool = false) -> Effect<Action> {
    let now = now
    return .run { [appletContext, database] _ in
      let isListed = try await database.write { db in
        try Counter.stepIfListed(id, by: step, now: now, in: db)
      }
      if reportingUnlisted, !isListed {
        appletContext.reportUnrecognizedLink()
      }
    } catch: { [logger] error, _ in
      logger.error("Could not change a count: \(String(describing: error), privacy: .public)")
    }
  }
}
