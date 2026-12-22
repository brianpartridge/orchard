import Foundation
import Testing
import URLRouting

@testable import CounterApplet

@Suite
struct CounterRouteTests {
  static let coffee = UUID(uuidString: "6F1C2A4E-0B7D-4E5A-9C3B-2D8E1F4A7B90")!

  @Test
  func theRootRoundTrips() throws {
    let request = try CounterRoute.router.print(.root)

    #expect(request == URLRequestData())
    #expect(try CounterRoute.router.parse(request) == .root)
  }

  @Test(arguments: [
    (CounterRoute.root, URLRequestData()),
    (.new(title: "Coffee"), URLRequestData(path: "new", query: ["title": ["Coffee"]])),
    (.new(title: "Flat white"), URLRequestData(path: "new", query: ["title": ["Flat white"]])),
    (.new(title: nil), URLRequestData(path: "new")),
    (.counter(coffee), URLRequestData(path: "6F1C2A4E-0B7D-4E5A-9C3B-2D8E1F4A7B90")),
    (.increment(coffee), URLRequestData(path: "6F1C2A4E-0B7D-4E5A-9C3B-2D8E1F4A7B90/increment")),
    (.decrement(coffee), URLRequestData(path: "6F1C2A4E-0B7D-4E5A-9C3B-2D8E1F4A7B90/decrement")),
  ])
  func everyRouteRoundTrips(route: CounterRoute, request: URLRequestData) throws {
    #expect(try CounterRoute.router.print(route) == request)
    #expect(try CounterRoute.router.parse(request) == route)
  }

  @Test
  func anIDInLowerCaseParses() throws {
    let request = URLRequestData(path: "6f1c2a4e-0b7d-4e5a-9c3b-2d8e1f4a7b90/increment")

    #expect(try CounterRoute.router.parse(request) == .increment(Self.coffee))
  }

  @Test(arguments: [
    "6F1C2A4E",
    "6F1C2A4E-0B7D-4E5A-9C3B-2D8E1F4A7B9Z/increment",
    "1/decrement",
    "coffee/increment",
    "6F1C2A4E-0B7D-4E5A-9C3B-2D8E1F4A7B90/reset",
    "6F1C2A4E-0B7D-4E5A-9C3B-2D8E1F4A7B90/increment/extra",
  ])
  func rejectsABadID(path: String) {
    #expect(throws: (any Error).self) {
      try CounterRoute.router.parse(URLRequestData(path: path))
    }
  }

  @Test(arguments: ["", " ", " \t "])
  func rejectsAnEmptyTitle(title: String) {
    #expect(throws: (any Error).self) {
      try CounterRoute.router.parse(URLRequestData(path: "new", query: ["title": [title]]))
    }
    #expect(throws: (any Error).self) {
      try CounterRoute.router.print(.new(title: title))
    }
  }

  @Test
  func aTitleFromALinkIsDecoded() throws {
    let request = try #require(URLRequestData(string: "orchard://counter/new?title=Flat%20white"))

    #expect(try CounterRoute.router.parse(request) == .new(title: "Flat white"))
  }

  @Test(arguments: ["nope", "nope/extra", "root", "new/extra"])
  func anUnknownPathIsNotRecognised(path: String) {
    #expect(throws: (any Error).self) {
      try CounterRoute.router.parse(URLRequestData(path: path))
    }
  }
}
