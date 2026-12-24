import ComposableArchitecture
import Foundation

/// One quote of the bundled list.
struct Quote: Codable, Equatable, Identifiable, Sendable {
  /// Author, work and number, such as `austen-persuasion-01`. It never
  /// changes, because `deliveries` keeps it.
  let id: String
  let text: String
  let author: String
  let work: String
  /// When the work was first published.
  let year: Int
  /// The full text that the quote was copied from.
  let source: String
}

/// Where Quotes gets its list of quotes.
///
/// Version 1 reads the list bundled in the app, so it works with no network.
/// A network source can replace it later without a change to the rest of the
/// applet.
@DependencyClient
struct QuoteProvider: Sendable {
  /// Every quote, in the order of the list.
  var quotes: @Sendable () throws -> [Quote]
}

extension QuoteProvider: DependencyKey {
  static var liveValue: QuoteProvider {
    QuoteProvider(quotes: { try bundled() })
  }

  static let testValue = QuoteProvider()

  /// A provider with the given quotes.
  static func fixed(_ quotes: [Quote]) -> QuoteProvider {
    QuoteProvider(quotes: { quotes })
  }

  /// Reads `Resources/quotes.json` from the module's bundle.
  static func bundled() throws -> [Quote] {
    guard let url = Bundle.module.url(forResource: "quotes", withExtension: "json") else {
      throw QuoteProviderError.noBundledList
    }
    return try JSONDecoder().decode([Quote].self, from: Data(contentsOf: url))
  }
}

enum QuoteProviderError: Error, Equatable {
  /// The app has no `quotes.json`.
  case noBundledList
}

extension DependencyValues {
  var quoteProvider: QuoteProvider {
    get { self[QuoteProvider.self] }
    set { self[QuoteProvider.self] = newValue }
  }
}
