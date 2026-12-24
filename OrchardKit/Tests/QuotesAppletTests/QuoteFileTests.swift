import Foundation
import Testing

@testable import QuotesApplet

/// The bundled list, as the live `QuoteProvider` reads it.
@Suite
struct QuoteFileTests {
  @Test
  func everyQuoteIsComplete() throws {
    let quotes = try QuoteProvider.liveValue.quotes()

    #expect(!quotes.isEmpty)
    for quote in quotes {
      #expect(!quote.id.isEmpty)
      #expect(!quote.text.isEmpty, "\(quote.id) has no text")
      #expect(quote.text.count <= 240, "\(quote.id) is longer than 240 characters")
      #expect(!quote.author.isEmpty, "\(quote.id) has no author")
      #expect(!quote.work.isEmpty, "\(quote.id) has no work")
      #expect((1...1930).contains(quote.year), "\(quote.id) is from \(quote.year)")
      #expect(quote.source.hasPrefix("https://www.gutenberg.org/"), "\(quote.id) has no Gutenberg source")
    }
  }

  @Test
  func idsAreUnique() throws {
    let ids = try QuoteProvider.liveValue.quotes().map(\.id)

    let repeated = Dictionary(grouping: ids, by: \.self).filter { $0.value.count > 1 }.keys
    #expect(repeated.isEmpty, "Repeated ids: \(repeated.sorted())")
  }
}
