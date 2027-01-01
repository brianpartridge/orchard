import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import SwiftUI
import os

/// The quotes of past days, newest first, or each favorite quote once. A tap
/// opens that day, or that favorite, on Today.
@Reducer struct HistoryFeature {
  @ObservableState struct State: Equatable {
    /// The filter: whether the list shows the favorite quotes instead of the days.
    var isFavoritesOnly = false
    /// What the list shows, newest first. `nil` until the first load ends.
    var entries: IdentifiedArrayOf<Entry>?
    /// Whether `entries` has the favorite quotes. It differs from the filter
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
    /// The filter is on, and no quote is a favorite.
    case noFavorites
  }

  /// One row of the list: a past day of this device, or a favorite quote.
  struct Entry: Equatable, Identifiable, Sendable {
    enum ID: Hashable, Sendable {
      /// A day of this device, with the id of its row in `deliveries`.
      case day(Delivery.ID)
      /// A favorite quote, with its id. This device may never have delivered it.
      case favorite(quoteID: String)
    }

    var id: ID
    /// The day of the row, or the newest date of the favorite.
    var day: QuoteDay
    var quote: Quote
    /// Whether the quote is a favorite.
    var isFavorite: Bool

    /// The midnight of `day` in UTC, which a format in UTC shows as that day
    /// in any calendar.
    var date: Date? {
      day.start(in: .gmt)
    }
  }

  enum Action: ViewAction {
    /// The clock passed midnight while History was on screen.
    case dayEnded
    case delegate(Delegate)
    /// The user removed every favorite from this device, after a change of
    /// the iCloud account.
    case favoritesRemoved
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
      /// The user wants to read the favorite quote `quoteID` on Today, with `date`.
      case favoriteTapped(quoteID: String, date: QuoteDay)
    }

    @CasePathable
    enum View {
      case entryTapped(Entry.ID)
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

      case .favoritesRemoved:
        // The list on screen follows at once. The next load reads the database.
        if state.entriesAreFavoritesOnly {
          // A list that never loaded stays `nil`, so it still shows the spinner.
          if state.entries != nil {
            state.entries = []
          }
        } else {
          for id in state.entries?.ids ?? [] {
            state.entries?[id: id]?.isFavorite = false
          }
        }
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

      case .view(.entryTapped(let id)):
        guard let entry = state.entries?[id: id] else { return .none }
        switch id {
        case .day:
          return .send(.delegate(.dayTapped(entry.day)))
        case .favorite(let quoteID):
          return .send(.delegate(.favoriteTapped(quoteID: quoteID, date: entry.day)))
        }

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

  /// Loads every day up to today, or each favorite quote once.
  private func load(isFavoritesOnly: Bool) -> Effect<Action> {
    let today = QuoteDay(date.now, in: timeZone).description
    return .run { [database, quoteProvider] send in
      let quotes = Dictionary(try quoteProvider.quotes().map { ($0.id, $0) }) { first, _ in first }
      let entries =
        isFavoritesOnly
        ? try await Self.favorites(quotes: quotes, in: database)
        : try await Self.days(through: today, quotes: quotes, in: database)
      await send(.loaded(entries, isFavoritesOnly: isFavoritesOnly))
    } catch: { [logger] error, send in
      guard !(error is CancellationError) else { return }
      logger.error("Could not load the history: \(String(describing: error), privacy: .public)")
      await send(.loadFailed(isFavoritesOnly: isFavoritesOnly))
    }
    .cancellable(id: CancelID.load, cancelInFlight: true)
  }

  /// Every day of this device up to `today`, newest first. A day after today
  /// has a row when its notification is scheduled, but no quote yet.
  private static func days(
    through today: String,
    quotes: [Quote.ID: Quote],
    in database: any DatabaseReader
  ) async throws -> IdentifiedArrayOf<Entry> {
    let (rows, favorites) = try await database.read { db in
      (try Delivery.history(through: today).fetchAll(db), try Favorite.quoteIDs(in: db))
    }
    // Quotes never leave the bundled list, so each row finds its quote. A
    // row that does not, or whose date does not read, is left out.
    let entries = rows.compactMap { row -> Entry? in
      guard let day = QuoteDay(row.date), let quote = quotes[row.quoteID] else { return nil }
      return Entry(id: .day(row.id), day: day, quote: quote, isFavorite: favorites.contains(row.quoteID))
    }
    return IdentifiedArray(uniqueElements: entries)
  }

  /// Each favorite quote once, by the newest date of its rows, newest first.
  /// A quote that this build does not have, such as one from a newer build on
  /// another device, or a date that does not read, is left out, and its rows stay.
  private static func favorites(
    quotes: [Quote.ID: Quote],
    in database: any DatabaseReader
  ) async throws -> IdentifiedArrayOf<Entry> {
    let favorites = try await database.read { db in try Favorite.newestFirst(in: db) }
    let entries = favorites.compactMap { favorite -> Entry? in
      guard let day = QuoteDay(favorite.date), let quote = quotes[favorite.quoteID] else { return nil }
      return Entry(id: .favorite(quoteID: favorite.quoteID), day: day, quote: quote, isFavorite: true)
    }
    return IdentifiedArray(uniqueElements: entries)
  }
}
