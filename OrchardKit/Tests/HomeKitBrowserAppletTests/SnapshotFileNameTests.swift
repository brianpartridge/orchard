import Foundation
import Testing

@testable import HomeKitBrowserApplet

@Suite
struct SnapshotFileNameTests {
  @Test
  func theNameHasTheHomeAndTheLocalTime() throws {
    let newYork = try #require(TimeZone(identifier: "America/New_York"))

    // 12 December 2026, 08:10 UTC, is 03:10 in New York.
    #expect(
      SnapshotConversion.fileName(homeName: "Maple House", date: movedAt, timeZone: newYork)
        == "HomeKitSnapshot-Maple-House-2026-12-12-0310.json"
    )
  }

  @Test
  func otherCharactersBecomeOneDash() throws {
    let utc = try #require(TimeZone(identifier: "UTC"))

    #expect(
      SnapshotConversion.fileName(homeName: " Maple & Birch's — House! ", date: movedAt, timeZone: utc)
        == "HomeKitSnapshot-Maple-Birch-s-House-2026-12-12-0810.json"
    )
  }
}
