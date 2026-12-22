import Dependencies
import Foundation
import SQLiteData

/// The quote of one date, a row of the `deliveries` table.
///
/// There is one row for each date. CloudKit cannot enforce that across
/// devices, so the schema does not say it. ``save(date:scheduledAt:in:quoteID:)``
/// keeps it: it updates the row of a date that has one.
@Table("deliveries")
struct Delivery: Identifiable, Equatable, Sendable {
  let id: UUID
  /// The day, as text such as `2026-12-11`. The text sorts in date order.
  var date = ""
  /// The id of the quote in the bundled list. It never changes once the row exists.
  var quoteID = ""
  /// When the notification of the date is due.
  var scheduledAt: Date
  /// When the user first opened the quote. `nil` until then.
  var openedAt: Date?
  var isFavorite = false
}

extension Delivery {
  /// The days of History: every date up to `today`, newest first. Future days
  /// already have rows, because the notifications are scheduled ahead.
  static func history(through today: String) -> SelectOf<Delivery> {
    Delivery.where { $0.date.lte(today) }.order { $0.date.desc() }
  }

  /// Saves the delivery of `date` and returns its row. Call it inside one
  /// write transaction, so the look-up and the write cannot interleave with
  /// another save.
  ///
  /// A date that has a row keeps its id, its quote, its favourite and its
  /// opened time. Only `scheduledAt` changes. `quoteID` is called only for a
  /// new date. When a date has more than one row, such as after a sync, the
  /// row with the lowest id is the date's row, on every device.
  static func save(
    date: String,
    scheduledAt: Date,
    in db: Database,
    quoteID: () throws -> String
  ) throws -> Delivery {
    if var existing = try Delivery.where({ $0.date.eq(date) }).order(by: \.id).fetchOne(db) {
      try Delivery.find(existing.id).update { $0.scheduledAt = scheduledAt }.execute(db)
      existing.scheduledAt = scheduledAt
      return existing
    }
    @Dependency(\.uuid) var uuid
    let delivery = Delivery(id: uuid(), date: date, quoteID: try quoteID(), scheduledAt: scheduledAt)
    try Delivery.insert { delivery }.execute(db)
    return delivery
  }
}
