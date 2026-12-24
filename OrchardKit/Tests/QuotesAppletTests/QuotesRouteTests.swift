import Foundation
import Testing
import URLRouting

@testable import QuotesApplet

@Suite
struct QuotesRouteTests {
  @Test
  func theRootRoundTrips() throws {
    let request = try QuotesRoute.router.print(.root)

    #expect(request == URLRequestData())
    #expect(try QuotesRoute.router.parse(request) == .root)
  }

  @Test(arguments: [
    (QuotesRoute.root, URLRequestData()),
    (.day(QuoteDay(year: 2026, month: 12, day: 11)!), URLRequestData(path: "day/2026-12-11")),
    (.day(QuoteDay(year: 2028, month: 2, day: 29)!), URLRequestData(path: "day/2028-02-29")),
    (.day(QuoteDay(year: 931, month: 1, day: 5)!), URLRequestData(path: "day/0931-01-05")),
    (.history, URLRequestData(path: "history")),
    (.settings, URLRequestData(path: "settings")),
  ])
  func everyRouteRoundTrips(route: QuotesRoute, request: URLRequestData) throws {
    #expect(try QuotesRoute.router.print(route) == request)
    #expect(try QuotesRoute.router.parse(request) == route)
  }

  @Test
  func aDayFromALinkParses() throws {
    let request = try #require(URLRequestData(string: "orchard://quotes/day/2026-12-11"))

    #expect(try QuotesRoute.router.parse(request) == .day(QuoteDay(year: 2026, month: 12, day: 11)!))
  }

  @Test(arguments: [
    "day/2026-02-29",
    "day/2100-02-29",
    "day/2026-04-31",
    "day/2026-13-01",
    "day/2026-00-10",
    "day/2026-12-00",
    "day/2026-12-32",
    "day/0000-01-01",
  ])
  func rejectsAnImpossibleDate(path: String) {
    #expect(throws: (any Error).self) {
      try QuotesRoute.router.parse(URLRequestData(path: path))
    }
  }

  @Test(arguments: [
    "day",
    "day/",
    "day/today",
    "day/2026-12-1",
    "day/2026-1-11",
    "day/26-12-11",
    "day/2026/12/11",
    "day/20261211",
    "day/2026-12-11T08:00",
    "day/+2026-12-11",
    "day/2026-12-11/extra",
    "day/2026-１２-11",
  ])
  func rejectsADayInAnotherForm(path: String) {
    #expect(throws: (any Error).self) {
      try QuotesRoute.router.parse(URLRequestData(path: path))
    }
  }

  @Test(arguments: ["nope", "nope/extra", "root", "history/extra", "settings/extra"])
  func anUnknownPathIsNotRecognised(path: String) {
    #expect(throws: (any Error).self) {
      try QuotesRoute.router.parse(URLRequestData(path: path))
    }
  }
}
