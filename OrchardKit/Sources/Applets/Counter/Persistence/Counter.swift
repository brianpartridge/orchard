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
  /// The counters of the list: every counter that is not deleted, in position order.
  static var listed: SelectOf<Counter> {
    Counter.where { $0.deletedAt.is(nil) }.order(by: \.position)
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
