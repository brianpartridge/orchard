import Testing
import URLRouting

@testable import CounterApplet

@Suite
struct CounterRouteTests {
  @Test
  func theRootRoundTrips() throws {
    let request = try CounterRoute.router.print(.root)

    #expect(request == URLRequestData())
    #expect(try CounterRoute.router.parse(request) == .root)
  }

  @Test(arguments: ["nope", "nope/extra", "root"])
  func anUnknownPathIsNotRecognised(path: String) {
    #expect(throws: (any Error).self) {
      try CounterRoute.router.parse(URLRequestData(path: path))
    }
  }
}
