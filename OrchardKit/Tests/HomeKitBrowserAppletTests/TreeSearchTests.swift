import Foundation
import HomeKitClient
import Testing

@testable import HomeKitBrowserApplet

@Suite
struct TreeSearchTests {
  let home = BrowserTree.homeItem(for: InventedHome.home, items: BrowserTree.items(for: InventedHome.home))

  @Test
  func findsACharacteristicByName() {
    let results = TreeSearch.results(in: home, matching: "Brightness")

    #expect(results.map(\.id) == [ItemID.downstairsBrightness, ItemID.brightness])
    #expect(results.map(\.kind) == [.characteristic, .characteristic])
    #expect(results.map(\.name) == ["Brightness", "Brightness"])
  }

  @Test
  func aResultShowsItsPath() {
    let results = TreeSearch.results(in: home, matching: "Brightness")

    #expect(
      results.map(\.path) == [
        "Maple House › Downstairs › Hall › Hall Light › Hall Light",
        "Maple House › Hall › Hall Light › Hall Light",
      ]
    )
  }

  @Test
  func ignoresCase() {
    let results = TreeSearch.results(in: home, matching: "bRIGHTness")

    #expect(results.map(\.id) == [ItemID.downstairsBrightness, ItemID.brightness])
  }

  @Test
  func trimsTheQuery() {
    let results = TreeSearch.results(in: home, matching: "  Brightness \n")

    #expect(results.map(\.id) == [ItemID.downstairsBrightness, ItemID.brightness])
  }

  @Test
  func aQueryOfSpacesFindsNothing() {
    #expect(TreeSearch.results(in: home, matching: "   ").isEmpty)
    #expect(TreeSearch.isSearching("   ") == false)
    #expect(TreeSearch.isSearching(" Hall ") == true)
  }

  @Test
  func findsTheHome() {
    let results = TreeSearch.results(in: home, matching: "maple")

    #expect(
      results == [
        TreeSearchResult(id: ItemID.home, kind: .home, name: "Maple House", path: "")
      ]
    )
  }

  @Test
  func findsARoomUnderTheHomeAndUnderItsZone() {
    let results = TreeSearch.results(in: home, matching: "Kitchen")

    #expect(
      results == [
        TreeSearchResult(
          id: ItemID.downstairsKitchen,
          kind: .room,
          name: "Kitchen",
          path: "Maple House › Downstairs"
        ),
        TreeSearchResult(
          id: ItemID.downstairsKitchenSensor,
          kind: .accessory,
          name: "Kitchen Sensor",
          path: "Maple House › Downstairs › Kitchen"
        ),
        TreeSearchResult(id: ItemID.kitchen, kind: .room, name: "Kitchen", path: "Maple House"),
        TreeSearchResult(
          id: ItemID.kitchenSensor,
          kind: .accessory,
          name: "Kitchen Sensor",
          path: "Maple House › Kitchen"
        ),
      ]
    )
  }

  @Test
  func findsNothingWithNoMatch() {
    #expect(TreeSearch.results(in: home, matching: "Balcony").isEmpty)
  }
}
