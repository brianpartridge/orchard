import Dependencies
import Foundation
import Platform

/// Gives a day its quote, with ``QuoteShuffle`` kept in Quotes' key-value
/// suite. It needs no network.
enum QuoteSelection {
  /// The key of the stored ``QuoteShuffle``.
  static let key = "shuffle.v1"

  /// One choice at a time. Two first uses at once would each pick a seed, and
  /// could give one day two quotes. Later choices are safe without it, since
  /// two of them make the same rounds, but they take it too.
  private static let lock = NSLock()

  /// The id of the quote of `day`, from `\.quoteProvider`.
  ///
  /// At first use it picks a seed with `\.withRandomNumberGenerator` and
  /// starts the first round today, by `\.date` and `\.timeZone`. A day
  /// before that has no quote, so this returns `nil`, as it does when the
  /// list is empty. It saves each new round before it returns.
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
      let ids = try quoteProvider.quotes().map(\.id)
      let stored = keyValueStore.value(forKey: key, default: QuoteShuffle?.none)
      guard
        var shuffle = stored
          ?? QuoteShuffle(
            seed: withRandomNumberGenerator { $0.next() },
            firstDay: QuoteDay(now, in: timeZone),
            ids: ids
          )
      else { return nil }
      let id = shuffle.quoteID(for: day, from: ids)
      if shuffle != stored {
        try keyValueStore.set(shuffle, forKey: key)
      }
      return id
    }
  }
}
