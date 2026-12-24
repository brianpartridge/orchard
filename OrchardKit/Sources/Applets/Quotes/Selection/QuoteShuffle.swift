/// The rule that gives each day its quote: the list, shuffled again for each
/// round.
///
/// A round is one shuffled pass through every quote, one quote a day, from
/// its first day. The next round starts the day after the last one ends. Each
/// round is stored once it is made, so a day keeps its quote, also when a
/// later build adds quotes. New quotes join the next round.
///
/// It is stored under `shuffle.v1` in Quotes' key-value suite.
struct QuoteShuffle: Codable, Equatable, Sendable {
  struct Round: Codable, Equatable, Sendable {
    /// The day of the first quote.
    let firstDay: QuoteDay
    /// The ids of the quotes, one for each day from `firstDay`.
    let ids: [String]

    /// The quote of `day`, or `nil` when the round does not cover it.
    func id(for day: QuoteDay) -> String? {
      let offset = firstDay.days(until: day)
      guard ids.indices.contains(offset) else { return nil }
      return ids[offset]
    }
  }

  /// Picked once, at first use. Round `n` is shuffled with `seed + n`.
  let seed: UInt64
  /// The rounds made so far, in order, with no gap between them.
  private(set) var rounds: [Round]

  /// A shuffle whose first round starts on `firstDay`, or `nil` when there
  /// is no quote.
  init?(seed: UInt64, firstDay: QuoteDay, ids: [String]) {
    guard !ids.isEmpty else { return nil }
    self.seed = seed
    self.rounds = [Self.round(0, seed: seed, firstDay: firstDay, ids: ids, after: nil)]
  }

  /// The quote of `day`. It makes the rounds up to `day` from `ids`, the
  /// quotes of the current list, when the stored rounds end before it.
  ///
  /// `nil` for a day before the first round, and when there is no quote.
  mutating func quoteID(for day: QuoteDay, from ids: [String]) -> String? {
    if let id = storedQuoteID(for: day) { return id }
    guard !ids.isEmpty else { return nil }
    while let last = rounds.last, let next = last.firstDay.adding(days: last.ids.count), next <= day {
      let round = Self.round(rounds.count, seed: seed, firstDay: next, ids: ids, after: last.ids.last)
      rounds.append(round)
      if let id = round.id(for: day) { return id }
    }
    return nil
  }

  /// The quote of `day` in the rounds made so far, or `nil` when none covers it.
  func storedQuoteID(for day: QuoteDay) -> String? {
    rounds.lazy.compactMap { $0.id(for: day) }.first
  }

  /// Round `number`: every id, shuffled with `seed + number`. When it would
  /// start with `previous`, the last quote of the round before, that quote
  /// moves to the end, so no quote comes two days in a row.
  ///
  /// The ids are sorted first, so the order of the list does not change it.
  private static func round(
    _ number: Int,
    seed: UInt64,
    firstDay: QuoteDay,
    ids: [String],
    after previous: String?
  ) -> Round {
    var generator = SeededGenerator(seed: seed &+ UInt64(number))
    var shuffled = generator.shuffled(ids.sorted())
    if shuffled.count > 1, shuffled.first == previous {
      shuffled.swapAt(0, shuffled.count - 1)
    }
    return Round(firstDay: firstDay, ids: shuffled)
  }
}
