import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import os

/// Recently Deleted: every deleted counter, the newest deletion first, each
/// with Restore. Nothing here removes a counter for good.
@Reducer struct RecentlyDeletedFeature {
  @ObservableState struct State: Equatable {
    /// Every deleted counter, the newest deletion first. It follows the database.
    @ObservationStateIgnored @FetchAll(Counter.recentlyDeleted) var counters: [Counter]
  }

  enum Action: ViewAction {
    case view(View)

    @CasePathable
    enum View: Equatable {
      /// Restore puts the counter back in the list, with its count.
      case restoreButtonTapped(Counter.ID)
    }
  }

  @Dependency(\.appletLogger) var logger
  @Dependency(\.date.now) var now
  @Dependency(\.defaultDatabase) var database

  var body: some Reducer<State, Action> {
    Reduce { _, action in
      switch action {
      case .view(.restoreButtonTapped(let id)):
        let now = now
        return .run { [database] _ in
          try await database.write { db in
            try Counter.restore(id, now: now, in: db)
          }
        } catch: { [logger] error, _ in
          logger.error("Could not restore a counter: \(String(describing: error), privacy: .public)")
        }
      }
    }
  }
}
