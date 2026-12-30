import AppletKit
import ComposableArchitecture
import Foundation
import Platform
import SQLiteData
import SwiftUI
import os

/// The quote of one day, with its favorite and share. It shows today, or a
/// past day that a link opened.
@Reducer struct TodayFeature {
  @ObservableState struct State: Equatable {
    /// The past day that a link opened. `nil` shows today.
    var linkedDay: QuoteDay?
    /// What the screen shows. `nil` until the first load ends.
    var page: Page?
  }

  /// What Today shows for its day.
  struct Page: Equatable, Sendable {
    var day: QuoteDay
    /// Whether `day` is today. A past day shows its date in the title.
    var isToday: Bool
    /// Whether the morning notification is on. When it is off, Today says so
    /// and links to Settings.
    var isMorningQuoteOn: Bool
    /// The day's quote. `nil` when the day has none, such as when the list of
    /// quotes is empty.
    var entry: Entry?

    /// The date of a past day, for the title: its midnight in UTC, which a
    /// format in UTC shows as that day in any calendar. `nil` for today.
    var pastDate: Date? {
      isToday ? nil : day.start(in: .gmt)
    }
  }

  /// The quote of the day and its row.
  struct Entry: Equatable, Sendable {
    var deliveryID: Delivery.ID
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
    /// The favorite of `deliveryID` was not saved, so it goes back to `isFavorite`.
    case favoriteNotSaved(deliveryID: Delivery.ID, isFavorite: Bool)
    /// The root changed `linkedDay`, for a link.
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
        return .merge(load(state.linkedDay), waitForMidnight())

      case .linkedDayChanged, .deliverySettingsChanged:
        return load(state.linkedDay)

      case .delegate:
        return .none

      case .favoriteNotSaved(let deliveryID, let isFavorite):
        guard state.page?.entry?.deliveryID == deliveryID else { return .none }
        state.page?.entry?.isFavorite = isFavorite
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
          await send(.favoriteNotSaved(deliveryID: entry.deliveryID, isFavorite: entry.isFavorite))
        }
        .cancellable(id: CancelID.favorite, cancelInFlight: true)

      case .view(.scenePhaseChanged(let phase)):
        // Orchard came back to the foreground, maybe on a new day.
        guard phase == .active else { return .none }
        return load(state.linkedDay)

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

  /// Loads the quote of `day`, or of today for `nil`.
  ///
  /// Today gets its row here if the scheduler has not made it yet, such as
  /// when the morning quote is off. A past day gets no row: a link opens only
  /// a day that has one.
  private func load(_ day: QuoteDay?) -> Effect<Action> {
    let now = date.now
    let today = QuoteDay(now, in: timeZone)
    let shown = day ?? today
    let isToday = shown == today
    let settings = keyValueStore.value(forKey: DeliverySettings.key, default: DeliverySettings())
    let scheduledAt =
      DeliveryPlanner.delivery(on: now, at: settings.time, calendar: calendar, timeZone: timeZone)?
      .scheduledAt ?? now
    return .run { [database, quoteProvider] send in
      // The quote and the id of a new row come from dependencies, and the
      // write runs on the database's own queue.
      let row = try await withEscapedDependencies { dependencies in
        try await database.write { db in
          try dependencies.yield {
            try Self.row(of: shown, isToday: isToday, scheduledAt: scheduledAt, in: db).map {
              (delivery: $0, isFavorite: try Favorite.isFavorite(quoteID: $0.quoteID, in: db))
            }
          }
        }
      }
      let entry = try row.flatMap { row in
        try quoteProvider.quotes().first { $0.id == row.delivery.quoteID }.map {
          Entry(deliveryID: row.delivery.id, quote: $0, isFavorite: row.isFavorite)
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
