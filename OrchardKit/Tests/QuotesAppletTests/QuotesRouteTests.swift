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

  @Test(arguments: ["nope", "nope/extra", "root"])
  func anUnknownPathIsNotRecognised(path: String) {
    #expect(throws: (any Error).self) {
      try QuotesRoute.router.parse(URLRequestData(path: path))
    }
  }
}
