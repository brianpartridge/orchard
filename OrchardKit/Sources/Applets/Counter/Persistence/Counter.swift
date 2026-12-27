import Foundation
import SQLiteData

/// One named counter, a row of the `counters` table.
///
/// Deleting a counter sets `deletedAt`. The row stays, so Recently Deleted can
/// restore it.
@Table("counters")
struct Counter: Identifiable, Equatable, Sendable {
  let id: UUID
  var title = ""
  var count = 0
  /// The place in the list. A drag gives a counter a value between its neighbours.
  var position = 0.0
  var createdAt: Date
  var updatedAt: Date
  var deletedAt: Date?
}

extension Counter {
  /// The counters of the list: every counter that is not deleted, in position
  /// order. A move can give a counter the position of a deleted one. When that
  /// one comes back, the id decides, as it does when a move spreads the rows out.
  static var listed: SelectOf<Counter> {
    Counter.where { $0.deletedAt.is(nil) }.order { ($0.position, $0.id) }
  }

  /// The position of a new counter: the last position plus 1, so it goes at
  /// the end. Deleted counters count too, so a restored counter never shares
  /// its place with a new one.
  static func positionAfterLast(_ db: Database) throws -> Double {
    let last = try Counter.select { $0.position.max() }.fetchOne(db) ?? nil
    return (last ?? 0) + 1
  }

  /// Whether the counter `id` is in the list: it exists and is not deleted.
  static func isListed(_ id: Counter.ID, in db: Database) throws -> Bool {
    try Counter.listed.where { $0.id.eq(id) }.fetchCount(db) > 0
  }

  /// Adds a counter with a count of 0 at the end of the list.
  static func add(id: Counter.ID, title: String, now: Date, in db: Database) throws {
    let position = try positionAfterLast(db)
    try Counter.insert {
      Counter(id: id, title: title, position: position, createdAt: now, updatedAt: now)
    }
    .execute(db)
  }

  /// Gives the counter `id` a new title, and keeps its count. A deleted
  /// counter keeps its old title.
  static func rename(_ id: Counter.ID, to title: String, now: Date, in db: Database) throws {
    try Counter.where { $0.id.eq(id) && $0.deletedAt.is(nil) }.update {
      $0.title = title
      $0.updatedAt = now
    }
    .execute(db)
  }

  /// The counters of Recently Deleted: every deleted counter, the newest
  /// deletion first. The id decides between two deleted at the same time.
  static var recentlyDeleted: SelectOf<Counter> {
    Counter.where { $0.deletedAt.isNot(nil) }.order { ($0.deletedAt.desc(), $0.id) }
  }

  /// Deletes the counter `id` softly: it sets `deletedAt`, and the row stays,
  /// so Recently Deleted can restore it. A deleted counter keeps its first date.
  static func softDelete(_ id: Counter.ID, now: Date, in db: Database) throws {
    try Counter.where { $0.id.eq(id) && $0.deletedAt.is(nil) }.update {
      $0.deletedAt = #bind(now)
      $0.updatedAt = now
    }
    .execute(db)
  }

  /// Puts the deleted counter `id` back in the list, at its old place and with its count.
  static func restore(_ id: Counter.ID, now: Date, in db: Database) throws {
    try Counter.where { $0.id.eq(id) && $0.deletedAt.isNot(nil) }.update {
      $0.deletedAt = #bind(nil)
      $0.updatedAt = now
    }
    .execute(db)
  }

  /// How close two neighbours may get before a move spreads every row out again.
  static let smallestGap = 0.000_001

  /// Moves the counter `id` between two neighbours of the list. It writes only
  /// that row, unless the neighbours are closer than ``smallestGap``. Then it
  /// first gives every row, deleted ones too, the positions 1, 2, 3 and so on,
  /// in its old order.
  ///
  /// - Parameters:
  ///   - previous: The counter just above the new place, or `nil` at the top.
  ///   - next: The counter just below the new place, or `nil` at the bottom.
  static func move(
    _ id: Counter.ID,
    after previous: Counter.ID?,
    before next: Counter.ID?,
    now: Date,
    in db: Database
  ) throws {
    var neighbours = try positions(of: previous, next, in: db)
    if let above = neighbours.above, let below = neighbours.below, below - above < smallestGap {
      try renumber(now: now, in: db)
      neighbours = try positions(of: previous, next, in: db)
    }
    let position: Double
    switch neighbours {
    case (let above?, let below?): position = (above + below) / 2
    case (let above?, nil): position = above + 1
    case (nil, let below?): position = below - 1
    case (nil, nil): return
    }
    try Counter.find(id).update {
      $0.position = position
      $0.updatedAt = now
    }
    .execute(db)
  }

  /// The positions of the counters `above` and `below`, when they exist.
  private static func positions(
    of above: Counter.ID?,
    _ below: Counter.ID?,
    in db: Database
  ) throws -> (above: Double?, below: Double?) {
    func position(of id: Counter.ID?) throws -> Double? {
      guard let id else { return nil }
      return try Counter.find(id).select(\.position).fetchOne(db)
    }
    return (try position(of: above), try position(of: below))
  }

  /// Gives every row the positions 1, 2, 3 and so on, in its present order.
  /// It writes only the rows whose position changes.
  private static func renumber(now: Date, in db: Database) throws {
    let ids = try Counter.order { ($0.position, $0.id) }.select(\.id).fetchAll(db)
    for (offset, id) in ids.enumerated() {
      let position = Double(offset + 1)
      try Counter.where { $0.id.eq(id) && $0.position.neq(position) }.update {
        $0.position = position
        $0.updatedAt = now
      }
      .execute(db)
    }
  }

  /// Whether one more would still fit: the count is below the largest number.
  var canIncrement: Bool { count < .max }

  /// Whether one less would still fit: the count is above the smallest number.
  var canDecrement: Bool { count > .min }

  /// Changes the count of the counter `id` by `step`. At the largest or the
  /// smallest number, a step that would pass it changes nothing.
  ///
  /// - Returns: Whether the counter is in the list. When it is not, nothing changes.
  static func stepIfListed(_ id: Counter.ID, by step: Int, now: Date, in db: Database) throws -> Bool {
    guard let count = try Counter.listed.where({ $0.id.eq(id) }).select(\.count).fetchOne(db) else {
      return false
    }
    let (next, overflow) = count.addingReportingOverflow(step)
    guard !overflow else { return true }
    try Counter.find(id).update {
      $0.count = next
      $0.updatedAt = now
    }
    .execute(db)
    return true
  }
}
