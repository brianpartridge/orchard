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
  func theNextStartIsTheNextMidnightInTheTimeZone() throws {
    let now = try Date.utc("2026-12-11T20:00:00.000")

    #expect(
      QuoteDay.nextStart(after: now, in: TimeZone(identifier: "Pacific/Auckland")!)
        == (try Date.utc("2026-12-12T11:00:00.000"))
    )
    #expect(
      QuoteDay.nextStart(after: now, in: TimeZone(identifier: "America/Los_Angeles")!)
        == (try Date.utc("2026-12-12T08:00:00.000"))
    )
  }

  @Test
  func daysSortInDateOrder() {
    #expect(QuoteDay("2026-12-11")! < QuoteDay("2026-12-12")!)
    #expect(QuoteDay("2026-11-30")! < QuoteDay("2026-12-01")!)
    #expect(QuoteDay("2025-12-31")! < QuoteDay("2026-01-01")!)
  }

  @Test
  func addingDaysCrossesMonthsAndYears() {
    #expect(QuoteDay("2026-12-11")!.adding(days: 1) == QuoteDay("2026-12-12"))
    #expect(QuoteDay("2026-12-31")!.adding(days: 1) == QuoteDay("2027-01-01"))
    #expect(QuoteDay("2028-02-28")!.adding(days: 1) == QuoteDay("2028-02-29"))
    #expect(QuoteDay("2026-03-01")!.adding(days: -1) == QuoteDay("2026-02-28"))
    #expect(QuoteDay("2026-12-11")!.adding(days: 365) == QuoteDay("2027-12-11"))
  }

  @Test
  func addingDaysPastTheLastYearGivesNoDay() {
    #expect(QuoteDay("9999-12-31")!.adding(days: 1) == nil)
    #expect(QuoteDay("0001-01-01")!.adding(days: -1) == nil)
  }

  @Test
  func countsTheDaysBetweenTwoDays() {
    #expect(QuoteDay("2026-12-11")!.days(until: QuoteDay("2026-12-11")!) == 0)
    #expect(QuoteDay("2026-12-11")!.days(until: QuoteDay("2027-01-01")!) == 21)
    #expect(QuoteDay("2028-01-01")!.days(until: QuoteDay("2029-01-01")!) == 366)
    #expect(QuoteDay("2026-12-11")!.days(until: QuoteDay("2026-12-01")!) == -10)
  }

  @Test
  func storesItsTextForm() throws {
    let day = try #require(QuoteDay("2026-12-11"))

    let data = try JSONEncoder().encode([day])

    #expect(String(decoding: data, as: UTF8.self) == #"["2026-12-11"]"#)
    #expect(try JSONDecoder().decode([QuoteDay].self, from: data) == [day])
  }

  @Test
  func refusesToDecodeADayThatDoesNotExist() {
    let data = Data(#"["2026-02-30"]"#.utf8)

    #expect(throws: DecodingError.self) { try JSONDecoder().decode([QuoteDay].self, from: data) }
  }
}
