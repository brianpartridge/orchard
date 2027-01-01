import Foundation
import HomeKitClient
import Testing

@testable import HomeKitBrowserApplet

@Suite
struct BrowserTreeTests {
  @Test
  func aHomeHasItsRoomsAndZonesInNameOrder() {
    let items = BrowserTree.items(for: InventedHome.home)

    #expect(items.map(\.name) == ["Downstairs", "Garage", "Hall", "Kitchen", "Study", "Upstairs"])
    #expect(items.map(\.kind) == [.zone, .room, .room, .room, .room, .zone])
    #expect(
      items.map(\.symbol) == [
        "square.stack.3d.up", "door.left.hand.open", "door.left.hand.open", "door.left.hand.open",
        "door.left.hand.open", "square.stack.3d.up",
      ]
    )
    #expect(items[0].id == ItemID.downstairs)
    #expect(items[2].id == ItemID.hall)
  }

  @Test
  func aZoneHasItsRooms() throws {
    let items = BrowserTree.items(for: InventedHome.home)
    let downstairs = try #require(items.first { $0.name == "Downstairs" })
    let upstairs = try #require(items.first { $0.name == "Upstairs" })

    #expect(downstairs.children?.map(\.name) == ["Hall", "Kitchen"])
    #expect(upstairs.children?.map(\.name) == ["Study"])
  }

  @Test
  func aRoomHasItsAccessories() throws {
    let items = BrowserTree.items(for: InventedHome.home)
    let hall = try #require(items.first { $0.id == ItemID.hall })
    let garage = try #require(items.first { $0.name == "Garage" })

    #expect(hall.children?.map(\.name) == ["Front Door Lock", "Hall Light"])
    #expect(hall.children?.map(\.symbol) == ["sensor", "sensor"])
    #expect(garage.children == nil)

    let hallLight = try #require(hall.children?.last)
    #expect(hallLight.id == ItemID.hallLight)
    let lightbulb = try #require(hallLight.children?.first)
    #expect(lightbulb.id == ItemID.lightbulb)
    #expect(lightbulb.symbol == "gearshape.2")
    #expect(lightbulb.children?.map(\.name) == ["Brightness", "Power State"])
    let brightness = try #require(lightbulb.children?.first)
    #expect(brightness.id == ItemID.brightness)
    #expect(brightness.kind == .characteristic)
    #expect(brightness.symbol == "waveform.path")
    #expect(brightness.nodeID == InventedHome.brightnessID)
    #expect(brightness.children == nil)
  }

  @Test
  func aRoomUnderAZoneHasItsOwnID() throws {
    let items = BrowserTree.items(for: InventedHome.home)
    let hall = try #require(items.first { $0.id == ItemID.hall })
    let downstairs = try #require(items.first { $0.id == ItemID.downstairs })
    let downstairsHall = try #require(downstairs.children?.first)

    #expect(downstairsHall.id == ItemID.downstairsHall)
    #expect(downstairsHall.id != hall.id)
    #expect(downstairsHall.nodeID == hall.nodeID)
    #expect(BrowserTree.item(withID: ItemID.downstairsBrightness, in: items)?.name == "Brightness")
  }

  @Test
  func aServiceWithNoNameShowsItsType() throws {
    let items = BrowserTree.items(for: InventedHome.home)
    let kitchen = try #require(items.first { $0.name == "Kitchen" })
    let sensor = try #require(kitchen.children?.first)

    #expect(sensor.children?.map(\.name) == ["air-quality"])
    #expect(BrowserTree.friendlyType(of: "public.hap.service.lightbulb") == "lightbulb")
    #expect(BrowserTree.friendlyType(of: "lightbulb") == "lightbulb")
  }

  @Test
  func equalNamesKeepAFixedOrder() {
    let firstID = UUID(0x901)
    let secondID = UUID(0x902)
    let zoneID = UUID(0x903)
    let home = Home(
      id: InventedHome.homeID,
      name: "Maple House",
      isPrimary: true,
      currentUserName: nil,
      rooms: [
        Room(id: secondID, name: "Hall", accessoryIDs: []),
        Room(id: firstID, name: "Hall", accessoryIDs: []),
      ],
      zones: [Zone(id: zoneID, name: "Hall", roomIDs: [])],
      accessories: []
    )

    let items = BrowserTree.items(for: home)

    #expect(items.map(\.kind) == [.room, .room, .zone])
    #expect(items.map(\.nodeID) == [firstID, secondID, zoneID])
  }

  @Test
  func aHomeWithNoRoomsIsEmpty() {
    var home = InventedHome.home
    home.rooms = []
    home.zones = []

    #expect(BrowserTree.items(for: home).isEmpty)
  }
}
