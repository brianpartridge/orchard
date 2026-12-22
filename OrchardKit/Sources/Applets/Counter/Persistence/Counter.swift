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
}
