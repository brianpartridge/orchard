import AppletKit
import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import SwiftUI
import os

/// One quote, with its favorite and share. It shows today, a past day that a
/// link opened, or a favorite quote that History opened.
@Reducer struct TodayFeature {
  @ObservableState struct State: Equatable {
    /// What a link or History opened. `nil` shows today.
    var linkedDay: Linked?
    /// What the screen shows. `nil` until the first load ends.
    var page: Page?
  }

  /// What Today shows in place of today.
  enum Linked: Equatable, Sendable {
    /// A past day that a link opened. It has a row in `deliveries`.
    case day(QuoteDay)
    /// The favorite quote `quoteID`, with the date of the favorite. No day of
    /// this device needs to have it, and Today makes no row for it.
    case favorite(quoteID: String, date: QuoteDay)
  }

  /// What Today shows.
  struct Page: Equatable, Sendable {
    /// The day, or the date of a favorite.
    var day: QuoteDay
    /// Whether Today shows today. Otherwise the title is the date of `day`.
    var isToday: Bool
    /// Whether the morning notification is on. When it is off, Today says so
    /// and links to Settings.
    var isMorningQuoteOn: Bool
    /// The quote. `nil` when there is none, such as when the list of quotes is
    /// empty, or this build does not have the quote of a favorite.
    var entry: Entry?

    /// The date of a past day or a favorite, for the title: its midnight in
    /// UTC, which a format in UTC shows as that day in any calendar. `nil`
    /// for today.
    var pastDate: Date? {
      isToday ? nil : day.start(in: .gmt)
    }
  }

  /// The quote that Today shows.
  struct Entry: Equatable, Sendable {
    var quote: Quote
    /// Whether the quote is a favorite, on any day that shows it.
    var isFavorite: Bool

    /// What Share sends: the quote and its author.
    var shareText: String {
      String(
        localized: "“\(quote.text)” — \(quote.author)",
        bundle: .module,
        comment: "Quotes: the text that Share sends. The first value is the quote, the second its author."
      )
    }
  }

  enum Action: ViewAction {
    /// The clock passed midnight while Today was on screen.
    case dayEnded
    case delegate(Delegate)
    /// Settings saved `settings.v1`, so the note about the morning quote may change.
    case deliverySettingsChanged
    /// The favorite of the quote `quoteID` was not saved, so it goes back to `isFavorite`.
    case favoriteNotSaved(quoteID: Quote.ID, isFavorite: Bool)
    /// The user removed every favorite from this device, after a change of
    /// the iCloud account.
    case favoritesRemoved
    /// The root changed `linkedDay`, for a link or a tap in History.
    case linkedDayChanged
    case loaded(Page)
    /// The device's time zone changed while Today was on screen.
    case timeZoneChanged
    case view(View)

    @CasePathable
    enum Delegate {
      /// The user wants Quotes' Settings, to turn the morning quote on.
      case settingsLinkTapped
    }

    @CasePathable
    enum View {
      case favoriteButtonTapped
      case scenePhaseChanged(ScenePhase)
      case settingsLinkTapped
      /// Today appeared. Its work ends when Today goes away.
      case task
    }
  }

  enum CancelID {
    /// A newer favorite replaces the write of an older one.
    case favorite
    /// A newer load replaces an older one, so an older day never arrives after it.
    case load
    /// The wait for the next midnight. A newer wait replaces it, and it ends when Today goes away.
    case midnight
  }

  @Dependency(\.appletLogger) var logger
  @Dependency(\.calendar) var calendar
  @Dependency(\.continuousClock) var clock
  @Dependency(\.date) var date
  @Dependency(\.defaultDatabase) var database
  @Dependency(\.keyValueStore) var keyValueStore
  @Dependency(\.quoteProvider) var quoteProvider
  @Dependency(\.timeZone) var timeZone
  @Dependency(\.timeZoneChanges) var timeZoneChanges
  @Dependency(\.uuid) var uuid

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .dayEnded, .timeZoneChanged:
        // The wait goes on under a favorite, for when a link goes back to today.
        return .merge(reloadUnlessFavorite(state.linkedDay), waitForMidnight())

      case .linkedDayChanged, .deliverySettingsChanged:
        return load(state.linkedDay)

      case .delegate:
        return .none

      case .favoriteNotSaved(let quoteID, let isFavorite):
        guard state.page?.entry?.quote.id == quoteID else { return .none }
        state.page?.entry?.isFavorite = isFavorite
        return .none

      case .favoritesRemoved:
        // The heart follows at once. The next load reads the database.
        state.page?.entry?.isFavorite = false
        return .none

      case .loaded(let page):
        state.page = page
        return .none

      case .view(.favoriteButtonTapped):
        guard let page = state.page, let entry = page.entry else { return .none }
        let isFavorite = !entry.isFavorite
        state.page?.entry?.isFavorite = isFavorite
        let now = date.now
        return .run { [database, uuid] _ in
          try await database.write { db in
            if isFavorite {
              try Favorite.add(quoteID: entry.quote.id, date: page.day.description, now: now, in: db) {
                uuid()
              }
            } else {
              try Favorite.remove(quoteID: entry.quote.id, now: now, in: db)
            }
          }
        } catch: { [logger] error, send in
          guard !(error is CancellationError) else { return }
          logger.error("Could not save the favorite: \(String(describing: error), privacy: .public)")
          await send(.favoriteNotSaved(quoteID: entry.quote.id, isFavorite: entry.isFavorite))
        }
        .cancellable(id: CancelID.favorite, cancelInFlight: true)

      case .view(.scenePhaseChanged(let phase)):
        // Orchard came back to the foreground, maybe on a new day.
        guard phase == .active else { return .none }
        return reloadUnlessFavorite(state.linkedDay)

      case .view(.settingsLinkTapped):
        return .send(.delegate(.settingsLinkTapped))

      case .view(.task):
        return .merge(
          load(state.linkedDay),
          waitForMidnight(),
          .run { [timeZoneChanges] send in
            // The wait for midnight starts again at each midnight and each
            // change, outside this effect, so it ends here with Today. This
            // runs after the old task wakes from its cancellation, so it
            // assumes that Today does not disappear and appear again in one
            // update. As the root of a navigation stack, it does not.
            defer { Task.cancel(id: CancelID.midnight) }
            for await _ in timeZoneChanges.changes() {
              await send(.timeZoneChanged)
            }
            // A stream that finishes, such as the client's default, must not
            // end the wait for midnight while Today is on screen.
            try await Task.never()
          }
        )
      }
    }
  }

  /// Sends `.dayEnded` at the next midnight, and replaces an older wait.
  ///
  /// The wait starts from `\.date` and `\.timeZone` now. So a wait that ended
  /// late, after the device slept, does not move the next midnight, and a
  /// change of the time zone moves the wait to the new zone's midnight.
  private func waitForMidnight() -> Effect<Action> {
    let now = date.now
    guard let next = QuoteDay.nextStart(after: now, in: timeZone) else { return .none }
    return .run { [clock] send in
      try await clock.sleep(for: .seconds(next.timeIntervalSince(now)))
      await send(.dayEnded)
    }
    .cancellable(id: CancelID.midnight, cancelInFlight: true)
  }

  /// Loads `linked` again, except a favorite: midnight, a new time zone and
  /// the foreground change nothing on its page.
  private func reloadUnlessFavorite(_ linked: Linked?) -> Effect<Action> {
    if case .favorite = linked { return .none }
    return load(linked)
  }

  /// Loads what `linked` names, or today for `nil`.
  ///
  /// Today gets its row here if the scheduler has not made it yet, such as
  /// when the morning quote is off. A past day gets no row: a link opens only
  /// a day that has one. A favorite gets no row either: it shows its quote,
  /// with its date, whether a day of this device has it or not.
  private func load(_ linked: Linked?) -> Effect<Action> {
    let now = date.now
    let today = QuoteDay(now, in: timeZone)
    let shown: QuoteDay
    let isToday: Bool
    let favoriteQuoteID: String?
    switch linked {
    case nil:
      (shown, isToday, favoriteQuoteID) = (today, true, nil)
    case .day(let day):
      (shown, isToday, favoriteQuoteID) = (day, day == today, nil)
    case .favorite(let quoteID, let date):
      // The title is always the favorite's date, so midnight leaves it alone.
      (shown, isToday, favoriteQuoteID) = (date, false, quoteID)
    }
    let settings = keyValueStore.value(forKey: DeliverySettings.key, default: DeliverySettings())
    let scheduledAt =
      DeliveryPlanner.delivery(on: now, at: settings.time, calendar: calendar, timeZone: timeZone)?
      .scheduledAt ?? now
    return .run { [database, quoteProvider] send in
      // The quote and the id of a new row come from dependencies, and the
      // write runs on the database's own queue.
      let shownQuote = try await withEscapedDependencies { dependencies in
        try await database.write { db in
          try dependencies.yield {
            let quoteID =
              try favoriteQuoteID
              ?? Self.row(of: shown, isToday: isToday, scheduledAt: scheduledAt, in: db)?.quoteID
            return try quoteID.map { (id: $0, isFavorite: try Favorite.isFavorite(quoteID: $0, in: db)) }
          }
        }
      }
      let entry = try shownQuote.flatMap { shownQuote in
        try quoteProvider.quotes().first { $0.id == shownQuote.id }.map {
          Entry(quote: $0, isFavorite: shownQuote.isFavorite)
        }
      }
      await send(
        .loaded(Page(day: shown, isToday: isToday, isMorningQuoteOn: settings.isOn, entry: entry))
      )
    } catch: { [logger] error, send in
      guard !(error is CancellationError) else { return }
      logger.error("Could not load the quote: \(String(describing: error), privacy: .public)")
      // The screen says that the day has no quote, rather than wait for ever.
      await send(.loaded(Page(day: shown, isToday: isToday, isMorningQuoteOn: settings.isOn, entry: nil)))
    }
    .cancellable(id: CancelID.load, cancelInFlight: true)
  }

  /// The row of `day`. Today gets a new row when it has none and has a quote.
  private static func row(
    of day: QuoteDay,
    isToday: Bool,
    scheduledAt: Date,
    in db: Database
  ) throws -> Delivery? {
    if let row = try Delivery.row(for: day.description, in: db) { return row }
    guard isToday, let quoteID = try QuoteSelection.quoteID(for: day) else { return nil }
    return try Delivery.save(date: day.description, scheduledAt: scheduledAt, in: db) { quoteID }
  }
}
