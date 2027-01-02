import Foundation
import HomeKitClient
import Testing

@testable import HomeKitBrowserApplet

@Suite
struct SnapshotConversionTests {
  @Test
  func exportSortsAsTheOldApp() {
    let home = SnapshotConversion.snapshot(
      of: InventedHome.home,
      values: [:],
      capturedAt: OldAppSnapshot.capturedAt,
      appVersion: OldAppSnapshot.appVersion
    ).home

    #expect(home.rooms.map(\.name) == ["Garage", "Hall", "Kitchen", "Study"])
    #expect(home.zones.map(\.name) == ["Downstairs", "Upstairs"])
    #expect(home.zones[0].roomNames == ["Hall", "Kitchen"])
    #expect(
      home.accessories.map(\.name) == ["Front Door Lock", "Hall Light", "Kitchen Sensor", "Study Thermostat"]
    )
    // A room's accessories, the services and the characteristics keep HomeKit's order.
    #expect(
      home.rooms[1].accessoryIdentifiers == [
        InventedHome.hallLightID.uuidString,
        InventedHome.frontDoorLockID.uuidString,
      ]
    )
    #expect(
      home.accessories[3].services[0].characteristics.map(\.localizedDescription) == [
        "Current Temperature",
        "Target Temperature",
        "Current Heating Cooling State",
      ]
    )
  }

  @Test
  func exportUsesTheNewestValues() {
    let home = SnapshotConversion.snapshot(
      of: InventedHome.home,
      values: [InventedHome.brightnessID: CharacteristicValue(homeKitValue: 42)],
      capturedAt: OldAppSnapshot.capturedAt,
      appVersion: OldAppSnapshot.appVersion
    ).home
    let hallLight = home.accessories[1].services[0].characteristics
    let frontDoorLock = home.accessories[0].services[0].characteristics

    #expect(hallLight.map(\.localizedDescription) == ["Power State", "Brightness"])
    #expect(hallLight.map(\.value) == ["false", "42"])
    #expect(frontDoorLock.map(\.localizedDescription) == ["Lock Current State"])
    #expect(frontDoorLock.map(\.value) == [nil])
  }

  @Test
  func aZoneFindsItsRoomsByName() throws {
    let home = try SnapshotConversion.home(
      from: snapshot(
        rooms: [
          RoomSnapshot(name: "Hall", uniqueIdentifier: UUID(1).uuidString, accessoryIdentifiers: []),
          RoomSnapshot(name: "Study", uniqueIdentifier: UUID(2).uuidString, accessoryIdentifiers: []),
        ],
        zones: [
          ZoneSnapshot(
            name: "Downstairs",
            uniqueIdentifier: UUID(3).uuidString,
            roomNames: ["Hall", "Attic"]
          )
        ]
      )
    )

    #expect(home.zones == [Zone(id: UUID(3), name: "Downstairs", roomIDs: [UUID(1)])])
  }

  @Test
  func twoRoomsWithOneNameDoNotCrash() throws {
    let home = try SnapshotConversion.home(
      from: snapshot(
        rooms: [
          RoomSnapshot(name: "Hall", uniqueIdentifier: UUID(1).uuidString, accessoryIdentifiers: []),
          RoomSnapshot(name: "Hall", uniqueIdentifier: UUID(2).uuidString, accessoryIdentifiers: []),
        ],
        zones: [
          ZoneSnapshot(name: "Downstairs", uniqueIdentifier: UUID(3).uuidString, roomNames: ["Hall"])
        ],
        accessories: [accessory(id: UUID(4).uuidString, roomName: "Hall")]
      )
    )

    #expect(home.zones == [Zone(id: UUID(3), name: "Downstairs", roomIDs: [UUID(1), UUID(2)])])
    #expect(home.accessories.map(\.roomID) == [UUID(1)])
  }

  @Test
  func anUnknownAccessoryIDIsLeftOut() throws {
    let home = try SnapshotConversion.home(
      from: snapshot(
        rooms: [
          RoomSnapshot(
            name: "Hall",
            uniqueIdentifier: UUID(1).uuidString,
            accessoryIdentifiers: [UUID(4).uuidString, UUID(5).uuidString]
          )
        ],
        accessories: [accessory(id: UUID(4).uuidString, roomName: "Hall")]
      )
    )

    #expect(home.rooms == [Room(id: UUID(1), name: "Hall", accessoryIDs: [UUID(4)])])
  }

  @Test
  func aBadIDIsNotASnapshot() {
    #expect(throws: SnapshotError.notASnapshot) {
      try SnapshotConversion.home(
        from: snapshot(
          rooms: [RoomSnapshot(name: "Hall", uniqueIdentifier: UUID(1).uuidString, accessoryIdentifiers: [])],
          accessories: [accessory(id: "hall-light", roomName: "Hall")]
        )
      )
    }
  }

  @Test
  func textThatIsNotJSONIsNotASnapshot() {
    #expect(throws: SnapshotError.notASnapshot) {
      try SnapshotConversion.home(from: Data("Maple House".utf8))
    }
    #expect(String(localized: SnapshotError.notASnapshot.reason) == "The file is not a HomeKit snapshot.")
  }

  private func snapshot(
    rooms: [RoomSnapshot],
    zones: [ZoneSnapshot] = [],
    accessories: [AccessorySnapshot] = []
  ) -> HomeKitSnapshot {
    HomeKitSnapshot(
      capturedAt: OldAppSnapshot.capturedAt,
      appVersion: OldAppSnapshot.appVersion,
      home: HomeSnapshot(
        name: "Maple House",
        uniqueIdentifier: InventedHome.homeID.uuidString,
        isPrimary: true,
        currentUserName: nil,
        rooms: rooms,
        zones: zones,
        accessories: accessories
      )
    )
  }

  private func accessory(id: String, roomName: String?) -> AccessorySnapshot {
    AccessorySnapshot(
      name: "Hall Light",
      uniqueIdentifier: id,
      manufacturer: nil,
      model: nil,
      firmwareVersion: nil,
      category: "Lightbulb",
      isReachable: true,
      isBridged: false,
      isBlocked: false,
      roomName: roomName,
      services: []
    )
  }
}
