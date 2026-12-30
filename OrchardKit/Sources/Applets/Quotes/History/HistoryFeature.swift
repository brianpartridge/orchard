import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import SwiftUI
import os

/// The quotes of past days, newest first, with a filter for favorites. A
/// tap opens that day on Today.
@Reducer struct HistoryFeature {
  @ObservableState struct State: Equatable {
    /// The filter: whether the list shows only favorites.
    var isFavoritesOnly = false
    /// The days that the list shows, newest first. `nil` until the first load ends.
    var entries: IdentifiedArrayOf<Entry>?
    /// Whether `entries` has only favorites. It differs from the filter
    /// while the list of a new filter loads.
    var entriesAreFavoritesOnly = false

    /// Why the list is empty, or `nil` while it loads or has days.
    var emptyState: EmptyState? {
      guard entries?.isEmpty == true else { return nil }
      return entriesAreFavoritesOnly ? .noFavorites : .noDays
    }
  }

  /// Why History has nothing to show.
  enum EmptyState: Equatable {
    /// No day has a quote yet.
    case noDays
    /// The filter is on, and no past day has a favorite quote.
    case noFavorites
  }

  /// One past day in the list.
  struct Entry: Equatable, Identifiable, Sendable {
    /// The id of the day's row.
    var id: Delivery.ID
    var day: QuoteDay
    var quote: Quote
    /// Whether the day's quote is a favorite.
    var isFavorite: Bool

    /// The day's midnight in UTC, which a format in UTC shows as that day in
    /// any calendar.
    var date: Date? {
      day.start(in: .gmt)
    }
  }

  enum Action: ViewAction {
    /// The clock passed midnight while History was on screen.
    case dayEnded
    case delegate(Delegate)
    case loaded(IdentifiedArrayOf<Entry>, isFavoritesOnly: Bool)
    /// The list of a filter could not be read.
    case loadFailed(isFavoritesOnly: Bool)
    /// The device's time zone changed while History was on screen.
    case timeZoneChanged
    case view(View)

    @CasePathable
    enum Delegate {
      /// The user wants to read `day` on Today.
      case dayTapped(QuoteDay)
    }

    @CasePathable
    enum View {
      case dayTapped(QuoteDay)
      case favoritesOnlyChanged(Bool)
      case scenePhaseChanged(ScenePhase)
      /// History appeared. Its work ends when History goes away.
      case task
    }
  }

  enum CancelID {
    /// A newer load replaces an older one, so an older list never arrives after it.
    case load
    /// The wait for the next midnight. A newer wait replaces it, and it ends when History goes away.
    case midnight
  }

  @Dependency(\.appletLogger) var logger
  @Dependency(\.continuousClock) var clock
  @Dependency(\.date) var date
  @Dependency(\.defaultDatabase) var database
  @Dependency(\.quoteProvider) var quoteProvider
  @Dependency(\.timeZone) var timeZone
  @Dependency(\.timeZoneChanges) var timeZoneChanges

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .dayEnded, .timeZoneChanged:
        return .merge(load(isFavoritesOnly: state.isFavoritesOnly), waitForMidnight())

      case .delegate:
        return .none

      case .loaded(let entries, let isFavoritesOnly):
        state.entries = entries
        state.entriesAreFavoritesOnly = isFavoritesOnly
        return .none

      case .loadFailed(let isFavoritesOnly):
        guard state.entries != nil else {
          // The spinner stops.
          state.entries = []
          state.entriesAreFavoritesOnly = isFavoritesOnly
          return .none
        }
        // The list on screen stays, and the filter goes back to the one of that list.
        state.isFavoritesOnly = state.entriesAreFavoritesOnly
        return .none

      case .view(.dayTapped(let day)):
        return .send(.delegate(.dayTapped(day)))

      case .view(.favoritesOnlyChanged(let isFavoritesOnly)):
        state.isFavoritesOnly = isFavoritesOnly
        return load(isFavoritesOnly: isFavoritesOnly)

      case .view(.scenePhaseChanged(let phase)):
        // Orchard came back to the foreground, maybe on a new day.
        guard phase == .active else { return .none }
        return load(isFavoritesOnly: state.isFavoritesOnly)

      case .view(.task):
        return .merge(
          load(isFavoritesOnly: state.isFavoritesOnly),
          waitForMidnight(),
          .run { [timeZoneChanges] send in
            // The wait for midnight starts again at each midnight and each
            // change, outside this effect, so it ends here with History. As
            // on Today, this assumes that History does not disappear and
            // appear again in one update.
            defer { Task.cancel(id: CancelID.midnight) }
            for await _ in timeZoneChanges.changes() {
              await send(.timeZoneChanged)
            }
            // A stream that finishes, such as the client's default, must not
            // end the wait for midnight while History is on screen.
            try await Task.never()
          }
        )
      }
    }
  }

  /// Sends `.dayEnded` at the next midnight, and replaces an older wait. It
  /// starts from `\.date` and `\.timeZone` now, as Today's wait does.
  private func waitForMidnight() -> Effect<Action> {
    let now = date.now
    guard let next = QuoteDay.nextStart(after: now, in: timeZone) else { return .none }
    return .run { [clock] send in
      try await clock.sleep(for: .seconds(next.timeIntervalSince(now)))
      await send(.dayEnded)
    }
    .cancellable(id: CancelID.midnight, cancelInFlight: true)
  }

  /// Loads every day up to today, or only the days whose quote is a favorite.
  /// A day after today has a row when its notification is scheduled, but no
  /// quote yet.
  private func load(isFavoritesOnly: Bool) -> Effect<Action> {
    let today = QuoteDay(date.now, in: timeZone).description
    return .run { [database, quoteProvider] send in
      let (rows, favorites) = try await database.read { db in
        (try Delivery.history(through: today).fetchAll(db), try Favorite.quoteIDs(in: db))
      }
      let quotes = Dictionary(try quoteProvider.quotes().map { ($0.id, $0) }) { first, _ in first }
      // Quotes never leave the bundled list, so each row finds its quote. A
      // row that does not, or whose date does not read, is left out.
      let entries = rows.compactMap { row -> Entry? in
        let isFavorite = favorites.contains(row.quoteID)
        guard !isFavoritesOnly || isFavorite else { return nil }
        guard let day = QuoteDay(row.date), let quote = quotes[row.quoteID] else { return nil }
        return Entry(id: row.id, day: day, quote: quote, isFavorite: isFavorite)
      }
      await send(.loaded(IdentifiedArray(uniqueElements: entries), isFavoritesOnly: isFavoritesOnly))
    } catch: { [logger] error, send in
      guard !(error is CancellationError) else { return }
      logger.error("Could not load the history: \(String(describing: error), privacy: .public)")
      await send(.loadFailed(isFavoritesOnly: isFavoritesOnly))
    }
    .cancellable(id: CancelID.load, cancelInFlight: true)
  }
}
