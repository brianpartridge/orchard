import Testing
import URLRouting

@testable import HomeKitBrowserApplet

@Suite
struct HomeKitBrowserRouteTests {
  @Test
  func theRootRoundTrips() throws {
    let request = try HomeKitBrowserRoute.router.print(.root)

    #expect(request == URLRequestData())
    #expect(try HomeKitBrowserRoute.router.parse(request) == .root)
  }

  @Test(arguments: ["home", "root", "nope/extra"])
  func rejectsAnotherPath(path: String) {
    #expect(throws: (any Error).self) {
      try HomeKitBrowserRoute.router.parse(URLRequestData(path: path))
    }
  }
}
