import Dependencies
import Foundation
import Platform
import Testing

@testable import QuotesApplet

@Suite
struct QuoteSelectionTests {
  /// Quotes' key-value suite, kept for the whole test, so a second choice
  /// reads what the first one saved, as after a relaunch.
  let store = quotesKeyValueStore()

  @Test
  func theSameDateGivesTheSameQuote() throws {
    let first = try choose("2026-12-20", from: ["a", "b", "c", "d", "e"])
    let afterARelaunch = try choose(
      "2026-12-20",
      from: ["a", "b", "c", "d", "e"],
      today: "2026-12-15",
      randomSeed: 99
    )
    let afterTheListGrew = try choose(
      "2026-12-20",
      from: ["a", "b", "c", "d", "e", "f", "g"],
      today: "2026-12-21",
      randomSeed: 7
    )

    #expect(first != nil)
    #expect(afterARelaunch == first)
    #expect(afterTheListGrew == first)
  }

  @Test
  func noRepeatInOneFullRound() throws {
    let quotes = ["a", "b", "c", "d", "e"]

    let chosen = [
      try choose("2026-12-11", from: quotes),
      try choose("2026-12-12", from: quotes),
      try choose("2026-12-13", from: quotes),
      try choose("2026-12-14", from: quotes),
      try choose("2026-12-15", from: quotes),
    ]

    #expect(Set(chosen) == Set(quotes))
  }

  @Test
  func aNewRoundDoesNotStartWithTheLastQuote() throws {
    let quotes = ["a", "b"]

    // Three rounds of two days. Each round must start with the quote that
    // did not end the round before, so the two quotes take turns. With the
    // seed 0, a round would repeat the last quote without that rule, so this
    // test fails without it.
    let chosen = [
      try choose("2026-12-11", from: quotes),
      try choose("2026-12-12", from: quotes),
      try choose("2026-12-13", from: quotes),
      try choose("2026-12-14", from: quotes),
      try choose("2026-12-15", from: quotes),
      try choose("2026-12-16", from: quotes),
    ]

    #expect(chosen[0] != chosen[1])
    #expect(chosen == [chosen[0], chosen[1], chosen[0], chosen[1], chosen[0], chosen[1]])
  }

  @Test
  func newQuotesJoinTheNextRound() throws {
    let firstRound = [
      try choose("2026-12-11", from: ["a", "b", "c"]),
      try choose("2026-12-12", from: ["a", "b", "c"]),
      try choose("2026-12-13", from: ["a", "b", "c"]),
    ]

    let grown = ["a", "b", "c", "d"]
    let firstRoundAgain = [
      try choose("2026-12-11", from: grown),
      try choose("2026-12-12", from: grown),
      try choose("2026-12-13", from: grown),
    ]
    let secondRound = [
      try choose("2026-12-14", from: grown),
      try choose("2026-12-15", from: grown),
      try choose("2026-12-16", from: grown),
      try choose("2026-12-17", from: grown),
    ]

    #expect(Set(firstRound) == ["a", "b", "c"])
    #expect(firstRoundAgain == firstRound)
    #expect(Set(secondRound) == ["a", "b", "c", "d"])
  }

  @Test
  func aDateBeforeTheFirstDayHasNoQuote() throws {
    #expect(try choose("2026-12-10", from: ["a", "b", "c"], today: "2026-12-11") == nil)
    #expect(try choose("2026-12-11", from: ["a", "b", "c"], today: "2026-12-12") != nil)
    #expect(try choose("2026-12-10", from: ["a", "b", "c"], today: "2026-12-12") == nil)
  }

  @Test
  func anEmptyListHasNoQuote() throws {
    #expect(try choose("2026-12-11", from: []) == nil)
  }

  @Test
  func aNewDayTooFarAheadHasNoQuote() throws {
    // 2027-12-12 is 366 days after 2026-12-11, and 2027-12-13 is one more.
    #expect(try choose("2027-12-13", from: ["a", "b", "c"], today: "2026-12-11") == nil)
    #expect(try choose("2027-12-12", from: ["a", "b", "c"], today: "2026-12-11") != nil)
  }

  @Test
  func aStoredDayNeedsNoList() throws {
    let first = try choose("2026-12-12", from: ["a", "b", "c"])

    let again = try withDependencies {
      $0.quoteProvider = QuoteProvider(quotes: { throw QuoteProviderError.noBundledList })
      $0.keyValueStore = store
      $0.date.now = try Date.utc("2026-12-11T12:00:00.000")
      $0.timeZone = TimeZone(identifier: "UTC")!
    } operation: {
      try QuoteSelection.quoteID(for: #require(QuoteDay("2026-12-12")))
    }

    #expect(first != nil)
    #expect(again == first)
  }

  @Test
  func theFirstUseSavesTheShuffle() throws {
    var random = SeededGenerator(seed: 42)
    let today = try #require(QuoteDay("2026-12-11"))

    _ = try choose("2026-12-11", from: ["a", "b", "c"], randomSeed: 42)

    let saved = try #require(store.value(forKey: "shuffle.v1", default: QuoteShuffle?.none))
    #expect(saved.seed == random.next())
    #expect(saved.rounds.map(\.firstDay) == [today])
  }

  /// The quote of `day` from a list with the ids `quotes`, chosen on
  /// `today` in UTC. A first use takes its seed from a generator with
  /// `randomSeed`.
  func choose(
    _ day: String,
    from quotes: [String],
    today: String = "2026-12-11",
    randomSeed: UInt64 = 0
  ) throws -> String? {
    try withDependencies {
      $0.quoteProvider = .fixed(quotes)
      $0.keyValueStore = store
      $0.date.now = try Date.utc("\(today)T12:00:00.000")
      $0.timeZone = TimeZone(identifier: "UTC")!
      $0.withRandomNumberGenerator = WithRandomNumberGenerator(SeededGenerator(seed: randomSeed))
    } operation: {
      try QuoteSelection.quoteID(for: #require(QuoteDay(day)))
    }
  }
}

@Suite
struct QuoteShuffleTests {
  @Test
  func aStoredShuffleKeepsItsSeedAndRounds() throws {
    let firstDay = try #require(QuoteDay("2026-12-11"))
    let shuffle = try #require(QuoteShuffle(seed: .max, firstDay: firstDay, ids: ["a", "b", "c"]))

    let data = try JSONEncoder().encode(shuffle)

    #expect(try JSONDecoder().decode(QuoteShuffle.self, from: data) == shuffle)
  }

  @Test
  func theOrderOfTheListDoesNotChangeTheShuffle() throws {
    let firstDay = try #require(QuoteDay("2026-12-11"))

    let sorted = QuoteShuffle(seed: 5, firstDay: firstDay, ids: ["a", "b", "c", "d"])
    let reversed = QuoteShuffle(seed: 5, firstDay: firstDay, ids: ["d", "c", "b", "a"])

    #expect(sorted == reversed)
  }
}

@Suite
struct SeededGeneratorTests {
  /// SplitMix64's published first outputs for the seed 0. If this fails, the
  /// method changed, and new rounds would differ from earlier builds.
  @Test
  func theMethodNeverChanges() {
    var generator = SeededGenerator(seed: 0)

    #expect(generator.next() == 0xE220_A839_7B1D_CDAF)
    #expect(generator.next() == 0x6E78_9E6A_A1B9_65F4)
    #expect(generator.next() == 0x06C4_5D18_8009_454F)
  }

  @Test
  func theSameSeedGivesTheSameShuffle() {
    var first = SeededGenerator(seed: 2026)
    var second = SeededGenerator(seed: 2026)

    #expect(first.shuffled(Array(0..<20)) == second.shuffled(Array(0..<20)))
  }

  @Test
  func aShuffleKeepsEveryElement() {
    var generator = SeededGenerator(seed: 1)

    #expect(generator.shuffled(Array(0..<20)).sorted() == Array(0..<20))
  }
}

extension QuoteProvider {
  /// A provider with one made-up quote for each of `ids`.
  static func fixed(_ ids: [String]) -> QuoteProvider {
    let quotes = ids.map { id in
      Quote(
        id: id,
        text: "Text of \(id).",
        author: "Author",
        work: "Work",
        year: 1900,
        source: "https://www.gutenberg.org/ebooks/1"
      )
    }
    return QuoteProvider(quotes: { quotes })
  }
}
