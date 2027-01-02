import Foundation
import HomeKitClient
import Testing

@testable import HomeKitBrowserApplet

@Suite
struct SnapshotFormatTests {
  @Test
  func aSnapshotFromTheOldAppOpens() throws {
    let home = try SnapshotConversion.home(from: Data(OldAppSnapshot.json.utf8))

    #expect(
      home
        == Home(
          id: InventedHome.homeID,
          name: "Maple House",
          isPrimary: true,
          currentUserName: "Alex Example",
          rooms: [
            Room(id: InventedHome.garageID, name: "Garage", accessoryIDs: []),
            Room(
              id: InventedHome.hallID,
              name: "Hall",
              accessoryIDs: [InventedHome.hallLightID, InventedHome.frontDoorLockID]
            ),
            Room(id: InventedHome.kitchenID, name: "Kitchen", accessoryIDs: [InventedHome.kitchenSensorID]),
            Room(id: InventedHome.studyID, name: "Study", accessoryIDs: [InventedHome.studyThermostatID]),
          ],
          zones: [
            Zone(
              id: InventedHome.downstairsID,
              name: "Downstairs",
              roomIDs: [InventedHome.hallID, InventedHome.kitchenID]
            ),
            Zone(id: InventedHome.upstairsID, name: "Upstairs", roomIDs: [InventedHome.studyID]),
          ],
          accessories: [
            withTextValues(InventedHome.frontDoorLock),
            withTextValues(InventedHome.hallLight),
            withTextValues(InventedHome.kitchenSensor),
            withTextValues(OldAppSnapshot.sparePlug),
            withTextValues(InventedHome.studyThermostat),
          ]
        )
    )
  }

  @Test
  func aHomeRoundTripsWithTheSameTree() throws {
    let snapshot = SnapshotConversion.snapshot(
      of: InventedHome.home,
      values: [:],
      capturedAt: OldAppSnapshot.capturedAt,
      appVersion: OldAppSnapshot.appVersion
    )
    let data = try HomeKitSnapshotEncoding.encoder.encode(snapshot)
    let home = try SnapshotConversion.home(from: data)
    // A snapshot keeps each value as text, so the tree of the home it came
    // from has only the text of each value too.
    let original = Home(
      id: InventedHome.homeID,
      name: InventedHome.home.name,
      isPrimary: InventedHome.home.isPrimary,
      currentUserName: InventedHome.home.currentUserName,
      rooms: InventedHome.home.rooms,
      zones: InventedHome.home.zones,
      accessories: InventedHome.home.accessories.map(withTextValues)
    )

    let items = BrowserTree.items(for: home)
    #expect(items == BrowserTree.items(for: original))
    #expect(details(of: items, in: home) == details(of: items, in: InventedHome.home))
  }

  @Test
  func exportHasTheOldKeysAndValues() throws {
    let snapshot = SnapshotConversion.snapshot(
      of: OldAppSnapshot.home,
      values: [:],
      capturedAt: OldAppSnapshot.capturedAt,
      appVersion: OldAppSnapshot.appVersion
    )
    let data = try HomeKitSnapshotEncoding.encoder.encode(snapshot)

    let exported = try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
    let old = try #require(
      try JSONSerialization.jsonObject(with: Data(OldAppSnapshot.json.utf8)) as? NSDictionary
    )
    #expect(exported == old)
  }

  @Test
  func aMissingOptionalIsLeftOut() throws {
    let snapshot = SnapshotConversion.snapshot(
      of: InventedHome.home,
      values: [:],
      capturedAt: OldAppSnapshot.capturedAt,
      appVersion: OldAppSnapshot.appVersion
    )
    let data = try HomeKitSnapshotEncoding.encoder.encode(snapshot)
    let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let home = try #require(json["home"] as? [String: Any])
    let accessories = try #require(home["accessories"] as? [[String: Any]])
    let frontDoorLock = accessories[0]
    let services = try #require(frontDoorLock["services"] as? [[String: Any]])
    let characteristics = try #require(services[0]["characteristics"] as? [[String: Any]])
    let lockCurrentState = characteristics[0]

    #expect(frontDoorLock["name"] as? String == "Front Door Lock")
    #expect(
      Set(frontDoorLock.keys) == [
        "category", "isBlocked", "isBridged", "isReachable", "name", "roomName", "services",
        "uniqueIdentifier",
      ]
    )
    #expect(lockCurrentState["localizedDescription"] as? String == "Lock Current State")
    #expect(
      Set(lockCurrentState.keys) == [
        "characteristicType", "localizedDescription", "properties", "uniqueIdentifier",
      ]
    )
  }

  @Test
  func theNoticeIsTheOldText() {
    let snapshot = HomeKitSnapshot(
      capturedAt: OldAppSnapshot.capturedAt,
      appVersion: OldAppSnapshot.appVersion,
      home: HomeSnapshot(
        name: "Maple House",
        uniqueIdentifier: InventedHome.homeID.uuidString,
        isPrimary: true,
        currentUserName: nil,
        rooms: [],
        zones: [],
        accessories: []
      )
    )

    #expect(
      snapshot.deviceLocalUUIDsNotice
        == "HomeKit uniqueIdentifier values are device-local — do not use for cross-device joins."
    )
  }

  /// The details of each item in `items` and under them, in tree order.
  private func details(of items: [TreeItem], in home: Home) -> [[DetailSection]] {
    items.flatMap { item in
      [NodeDetails.sections(for: item, in: home, values: [:])]
        + details(of: item.children ?? [], in: home)
    }
  }
}

/// `accessory` with only the text of each value, as a snapshot keeps it.
func withTextValues(_ accessory: Accessory) -> Accessory {
  var accessory = accessory
  accessory.services = accessory.services.map { service in
    var service = service
    service.characteristics = service.characteristics.map { characteristic in
      var characteristic = characteristic
      characteristic.value = characteristic.value.map { CharacteristicValue(text: $0.text) }
      return characteristic
    }
    return service
  }
  return accessory
}
