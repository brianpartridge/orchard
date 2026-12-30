import Foundation
import SQLiteData

/// A favorite quote, a row of the `favorites` table.
///
/// A favorite belongs to the quote, not to the day. A quote is a favorite when
/// any of its rows has no `deletedAt`, on every day that shows it. One quote
/// can have more than one row, such as after a sync of two devices, and it is
/// still one favorite. Removing a favorite sets `deletedAt`. Nothing deletes a row.
@Table("favorites")
struct Favorite: Identifiable, Equatable, Sendable {
  let id: UUID
  /// The id of the quote in the bundled list. It can name a quote that this
  /// build does not have.
  var quoteID = ""
  /// The day on which the quote became a favorite, as text such as `2026-12-11`.
  var date = ""
  var createdAt: Date
  var updatedAt: Date
  var deletedAt: Date?
}

extension Favorite {
  /// Every row that has no `deletedAt`.
  static var live: Where<Favorite> {
    Favorite.where { $0.deletedAt.is(nil) }
  }

  /// Whether the quote `quoteID` is a favorite: one of its rows has no `deletedAt`.
  static func isFavorite(quoteID: String, in db: Database) throws -> Bool {
    try live.where { $0.quoteID.eq(quoteID) }.fetchCount(db) > 0
  }

  /// The ids of every favorite quote.
  static func quoteIDs(in db: Database) throws -> Set<String> {
    Set(try live.select(\.quoteID).fetchAll(db))
  }

  /// Each favorite quote once, with the newest `date` of its rows that have no
  /// `deletedAt`: the newest first, then by quote id. A quote that this build
  /// does not have is in it too.
  static func newestFirst(in db: Database) throws -> [(quoteID: String, date: String)] {
    try live
      .group(by: \.quoteID)
      .order { ($0.date.max().desc(), $0.quoteID) }
      .select { ($0.quoteID, $0.date.max()) }
      .fetchAll(db)
      // Each group has a row, so `max` always has a date.
      .compactMap { quoteID, date in date.map { (quoteID: quoteID, date: $0) } }
  }

  /// Makes the quote `quoteID` a favorite on the day `date`. Call it inside
  /// one write transaction, so the look-up and the write cannot interleave
  /// with another write.
  ///
  /// The quote's newest row by `createdAt` gets no `deletedAt`, `date` and a
  /// new `updatedAt`. The id decides between two rows made at the same time.
  /// A quote with no row gets a new one, with the id from `newID`.
  static func add(
    quoteID: String,
    date: String,
    now: Date,
    in db: Database,
    newID: () -> Favorite.ID
  ) throws {
    let newest = try Favorite.where { $0.quoteID.eq(quoteID) }
      .order { ($0.createdAt.desc(), $0.id.desc()) }
      .select(\.id)
      .fetchOne(db)
    guard let newest else {
      try Favorite.insert {
        Favorite(id: newID(), quoteID: quoteID, date: date, createdAt: now, updatedAt: now)
      }
      .execute(db)
      return
    }
    try Favorite.find(newest).update {
      $0.date = date
      $0.updatedAt = now
      $0.deletedAt = #bind(nil)
    }
    .execute(db)
  }

  /// Makes the quote `quoteID` no longer a favorite: every row of the quote
  /// that has no `deletedAt` gets `deletedAt` and `updatedAt`. A row that was
  /// deleted before keeps its dates.
  static func remove(quoteID: String, now: Date, in db: Database) throws {
    try live.where { $0.quoteID.eq(quoteID) }.update {
      $0.deletedAt = #bind(now)
      $0.updatedAt = now
    }
    .execute(db)
  }
}
