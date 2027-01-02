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

  @Test
  func presetsRoundTrips() throws {
    let request = try ComfortZoneRoute.router.print(.presets)

    #expect(request == URLRequestData(path: "presets"))
    #expect(try ComfortZoneRoute.router.parse(request) == .presets)
  }

  @Test(arguments: ["home", "root", "zone/extra", "preset", "presets/extra", "Presets/"])
  func rejectsAnUnknownPath(path: String) {
    #expect(throws: (any Error).self) {
      try ComfortZoneRoute.router.parse(URLRequestData(path: path))
    }
  }
}
