import Testing
import URLRouting

@testable import ComfortZoneApplet

@Suite
struct ComfortZoneRouteTests {
  @Test
  func theRootRoundTrips() throws {
    let request = try ComfortZoneRoute.router.print(.root)

    #expect(request == URLRequestData())
    #expect(try ComfortZoneRoute.router.parse(request) == .root)
  }

  @Test(arguments: ["home", "root", "zone/extra"])
  func rejectsAnotherPath(path: String) {
    #expect(throws: (any Error).self) {
      try ComfortZoneRoute.router.parse(URLRequestData(path: path))
    }
  }
}
