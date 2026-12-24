import Foundation
import Testing

@testable import QuotesApplet

@Suite
struct QuoteDayTests {
  @Test
  func theTextFormHasFourDigitsForTheYear() {
    #expect(QuoteDay(year: 2026, month: 12, day: 11)?.description == "2026-12-11")
    #expect(QuoteDay(year: 931, month: 1, day: 5)?.description == "0931-01-05")
  }

  @Test
  func theTextFormGivesTheSameDay() {
    #expect(QuoteDay("2026-12-11") == QuoteDay(year: 2026, month: 12, day: 11))
  }

  @Test
  func aLeapDayExistsOnlyInALeapYear() {
    #expect(QuoteDay(year: 2028, month: 2, day: 29) != nil)
    #expect(QuoteDay(year: 2000, month: 2, day: 29) != nil)
    #expect(QuoteDay(year: 2026, month: 2, day: 29) == nil)
    #expect(QuoteDay(year: 2100, month: 2, day: 29) == nil)
  }

  @Test
  func theDayDependsOnTheTimeZone() throws {
    let now = try Date.utc("2026-12-11T20:00:00.000")

    #expect(QuoteDay(now, in: TimeZone(identifier: "Pacific/Auckland")!) == QuoteDay("2026-12-12"))
    #expect(QuoteDay(now, in: TimeZone(identifier: "America/Los_Angeles")!) == QuoteDay("2026-12-11"))
  }

  @Test
  func daysSortInDateOrder() {
    #expect(QuoteDay("2026-12-11")! < QuoteDay("2026-12-12")!)
    #expect(QuoteDay("2026-11-30")! < QuoteDay("2026-12-01")!)
    #expect(QuoteDay("2025-12-31")! < QuoteDay("2026-01-01")!)
  }
}
