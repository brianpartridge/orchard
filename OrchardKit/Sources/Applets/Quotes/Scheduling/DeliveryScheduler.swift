import AppletKit
import Dependencies
import Foundation
import Platform
import SQLiteData

/// Keeps the window of the next 14 daily notifications through Quotes'
/// scoped notification client.
enum DeliveryScheduler {
  /// The start of the id of every daily notification. The client adds
  /// Quotes' prefix, so the system sees `quotes.daily.2026-12-11`.
  private static let idPrefix = "daily."

  /// The id of the notification of `day`, such as `daily.2026-12-11`.
  private static func notificationID(for day: QuoteDay) -> String {
    idPrefix + day.description
  }

  /// Brings the pending notifications in line with ``DeliverySettings``. It
  /// is safe to run at any time and any number of times.
  ///
  /// When the notifications are off, it cancels every pending daily
  /// notification and changes nothing else. When they are on, it plans the
  /// window with ``DeliveryPlanner``, by `\.date`, `\.calendar` and
  /// `\.timeZone`. It first cancels the pending notifications of days that
  /// left the window, so the budget is never passed. Then, for each day, it
  /// saves the day's `deliveries` row and schedules its notification. A
  /// pending notification that is already right stays as it is. A day whose
  /// notification the system still shows as delivered keeps its row and gets
  /// no new notification. If the user cleared it, the day can get a second.
  ///
  /// It schedules nothing when Quotes' database is not open, because each
  /// notification needs its row first, or for a day that has no quote.
  ///
  /// Calls run one at a time in this process, so two at once give one
  /// window. A call that is cancelled while it waits for its turn does nothing.
  static func fillWindow() async throws {
    try await turn.run { try await fill() }
  }

  /// The one turn of the process. Quotes has one scope at a time, and its
  /// screens and its background refresh share it.
  private static let turn = TopUpTurn()

  private static func fill() async throws {
    @Dependency(\.keyValueStore) var keyValueStore
    @Dependency(\.notifications) var notifications
    @Dependency(\.quotesDatabaseStatus) var databaseStatus
    @Dependency(\.date.now) var now
    @Dependency(\.calendar) var calendar
    @Dependency(\.timeZone) var timeZone
    @Dependency(\.quoteProvider) var quoteProvider
    @Dependency(\.appletLogger) var logger

    let settings = keyValueStore.value(forKey: DeliverySettings.key, default: DeliverySettings())
    let pending = try await notifications.pending().filter { $0.id.hasPrefix(idPrefix) }

    guard settings.isOn else {
      if !pending.isEmpty {
        try await notifications.cancel(ids: pending.map(\.id))
      }
      return
    }
    guard databaseStatus == .open else {
      logger.error("Scheduled no quotes: the database is not open")
      return
    }

    let window = DeliveryPlanner.window(at: now, time: settings.time, calendar: calendar, timeZone: timeZone)
    let windowIDs = Set(window.map { notificationID(for: $0.day) })
    let leaving = pending.map(\.id).filter { !windowIDs.contains($0) }
    if !leaving.isEmpty {
      try await notifications.cancel(ids: leaving)
    }

    let quotes = Dictionary(
      try quoteProvider.quotes().map { ($0.id, $0) },
      uniquingKeysWith: { first, _ in first }
    )
    // The window can bring back a day whose notification the system already
    // delivered, when the time moves later that day or the device moves west.
    // That day keeps its row and gets no second notification.
    let delivered = Set(try await notifications.delivered().map(\.id).filter { $0.hasPrefix(idPrefix) })
    for planned in window where !delivered.contains(notificationID(for: planned.day)) {
      guard let delivery = try await save(planned) else { continue }
      guard let quote = quotes[delivery.quoteID] else {
        logger.error(
          "Scheduled no quote for \(delivery.date, privacy: .public): its quote is not in the list"
        )
        continue
      }
      let notification = try notification(for: planned, quote: quote)
      guard !pending.contains(notification) else { continue }
      try await notifications.schedule(notification)
    }
  }

  /// Saves the row of the planned day, in one transaction, and returns it.
  /// `nil` when the day is new and has no quote.
  private static func save(_ planned: PlannedDelivery) async throws -> Delivery? {
    @Dependency(\.defaultDatabase) var database
    do {
      // The quote and the id of a new row come from dependencies, and the
      // write runs on the database's own queue.
      return try await withEscapedDependencies { dependencies in
        try await database.write { db in
          try dependencies.yield {
            try Delivery.save(date: planned.day.description, scheduledAt: planned.scheduledAt, in: db) {
              guard let id = try QuoteSelection.quoteID(for: planned.day) else { throw NoQuote() }
              return id
            }
          }
        }
      }
    } catch is NoQuote {
      return nil
    }
  }

  /// The day has no quote, so it gets no row and no notification.
  private struct NoQuote: Error {}

  /// The notification of the planned day, which opens that day.
  private static func notification(for planned: PlannedDelivery, quote: Quote) throws -> AppletNotification {
    AppletNotification(
      id: notificationID(for: planned.day),
      title: String(
        localized: "Quote of the day",
        bundle: .module,
        comment: "Quotes: the title of the morning notification."
      ),
      body: String(
        localized: "\(quote.text) — \(quote.author)",
        bundle: .module,
        comment:
          "Quotes: the text of the morning notification. The first value is the quote, the second its author."
      ),
      dateComponents: planned.dateComponents,
      link: try link(to: planned.day)
    )
  }

  /// `orchard://quotes/day/2026-12-11`, printed from ``QuotesRoute``.
  private static func link(to day: QuoteDay) throws -> URL {
    let request = try QuotesRoute.router.print(.day(day))
    guard let url = DeepLink.applet(QuotesApplet.id, request).url else { throw NoLink() }
    return url
  }

  /// The link of a day did not print as a URL.
  private struct NoLink: Error {}
}
