import Dependencies
import Foundation
import Platform

/// Gives a day its quote, with ``QuoteShuffle`` kept in Quotes' key-value
/// suite. It needs no network.
enum QuoteSelection {
  /// The key of the stored ``QuoteShuffle``.
  static let key = "shuffle.v1"

  /// How far after today a day can get a new quote. The notifications look
  /// 14 days ahead. The limit stops a request for a far day from saving
  /// thousands of rounds. It does not stop a clock set years ahead, because
  /// today moves with the clock.
  static let maximumDaysAhead = 366

  /// One choice at a time. Two first uses at once would each pick a seed, and
  /// could give one day two quotes. Later choices are safe without it, since
  /// two of them make the same rounds, but they take it too.
  private static let lock = NSLock()

  /// The id of the quote of `day`.
  ///
  /// A day that a stored round covers gets its quote from that round. For
  /// any other day it reads the list from `\.quoteProvider`.
  ///
  /// At first use it picks a seed with `\.withRandomNumberGenerator` and
  /// starts the first round today, by `\.date` and `\.timeZone`. It returns
  /// `nil` for a day before that, for a new day more than
  /// ``maximumDaysAhead`` after today, and when the list is empty. It saves
  /// each new round before it returns.
  ///
  /// Ask for a day only when it has no row in `deliveries`. A row keeps its
  /// quote.
  static func quoteID(for day: QuoteDay) throws -> String? {
    @Dependency(\.quoteProvider) var quoteProvider
    @Dependency(\.keyValueStore) var keyValueStore
    @Dependency(\.date.now) var now
    @Dependency(\.timeZone) var timeZone
    @Dependency(\.withRandomNumberGenerator) var withRandomNumberGenerator

    return try lock.withLock {
      let stored = keyValueStore.value(forKey: key, default: QuoteShuffle?.none)
      if let id = stored?.storedQuoteID(for: day) { return id }

      let today = QuoteDay(now, in: timeZone)
      guard today.days(until: day) <= maximumDaysAhead else { return nil }
      let ids = try quoteProvider.quotes().map(\.id)
      guard
        var shuffle = stored
          ?? QuoteShuffle(seed: withRandomNumberGenerator { $0.next() }, firstDay: today, ids: ids)
      else { return nil }
      let id = shuffle.quoteID(for: day, from: ids)
      if shuffle != stored {
        try keyValueStore.set(shuffle, forKey: key)
      }
      return id
    }
  }
}
