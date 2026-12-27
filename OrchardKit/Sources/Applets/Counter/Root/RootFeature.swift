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
    case view(View)

    @CasePathable
    enum View: Equatable {
      case addButtonTapped
      case decrementButtonTapped(Counter.ID)
      case incrementButtonTapped(Counter.ID)
      /// The list scrolled to ``State/scrollTarget``.
      case scrolledToTarget
      /// A tap on a counter's title renames it.
      case titleTapped(Counter.ID)
    }
  }

  @Dependency(\.appletContext) var appletContext
  @Dependency(\.appletLogger) var logger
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

      case .view(.addButtonTapped):
        state.edit = EditFeature.State()
        return .none

      case .view(.decrementButtonTapped(let id)):
        return step(id, by: -1)

      case .view(.incrementButtonTapped(let id)):
        return step(id, by: 1)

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
      return reportingAnUnlistedCounter { [database] in
        try await database.write { db in
          try Counter.add(id: id, title: title, now: now, in: db)
        }
        return true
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
  ///   recognised" when the counter is not in the list. A link sets it. A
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

  /// Runs `link`, which returns `true` when the counter that it names is in
  /// the list. When it is not, the shell shows "Link not recognised".
  private func reportingAnUnlistedCounter(
    _ link: @escaping @Sendable () async throws -> Bool
  ) -> Effect<Action> {
    .run { [appletContext] _ in
      if try await !link() {
        appletContext.reportUnrecognizedLink()
      }
    } catch: { [logger] error, _ in
      logger.error("Could not follow a link: \(String(describing: error), privacy: .public)")
    }
  }
}
