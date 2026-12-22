import AppletKit
import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import os

/// The list of counters, and what each link does.
@Reducer struct RootFeature {
  @ObservableState struct State: Equatable {
    /// Whether Counter's database opened. When it did not, the screen says that the data is safe.
    var databaseStatus: CounterDatabaseStatus
    /// How many counters the list has. The screen shows it until the list
    /// screen comes, so that a link has a visible effect.
    @ObservationStateIgnored @FetchOne var counterCount: Int

    init(databaseStatus: CounterDatabaseStatus) {
      self.databaseStatus = databaseStatus
      // Nothing reads the file when it did not open.
      _counterCount =
        databaseStatus == .open
        ? FetchOne(wrappedValue: 0, Counter.listed.count())
        : FetchOne(wrappedValue: 0)
    }
  }

  enum Action {
    /// A link opened Counter at `route`.
    case open(CounterRoute)
  }

  @Dependency(\.appletContext) var appletContext
  @Dependency(\.appletLogger) var logger
  @Dependency(\.date.now) var now
  @Dependency(\.defaultDatabase) var database
  @Dependency(\.uuid) var uuid

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .open(let route):
        // The screen says that the data is safe, and nothing touches the file.
        guard state.databaseStatus == .open else { return .none }
        return follow(route)
      }
    }
  }

  /// Does what `route` asks. Each write is one transaction.
  private func follow(_ route: CounterRoute) -> Effect<Action> {
    switch route {
    case .root, .new(title: nil):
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
      return reportingAnUnlistedCounter { [database] in
        try await database.read { db in try Counter.isListed(id, in: db) }
      }

    case .increment(let id):
      return step(id, by: 1)

    case .decrement(let id):
      return step(id, by: -1)
    }
  }

  private func step(_ id: Counter.ID, by step: Int) -> Effect<Action> {
    let now = now
    return reportingAnUnlistedCounter { [database] in
      try await database.write { db in try Counter.stepIfListed(id, by: step, now: now, in: db) }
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
