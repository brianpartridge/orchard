import Foundation
import HomeKitClient
import Testing

@testable import HomeKitBrowserApplet

@Suite
struct NodeDetailsTests {
  let items = BrowserTree.items(for: InventedHome.home)

  func sections(
    of id: TreeItem.ID,
    in home: Home = InventedHome.home,
    values: [UUID: CharacteristicValue] = [:]
  ) throws -> [DetailSection] {
    let item = try #require(BrowserTree.item(withID: id, in: BrowserTree.items(for: home)))
    return NodeDetails.sections(for: item, in: home, values: values)
  }

  @Test
  func aHomeShowsItsCountsAndUser() {
    let item = TreeItem(
      id: ItemID.home,
      kind: .home,
      nodeID: InventedHome.homeID,
      name: "Maple House",
      value: nil,
      children: items
    )

    #expect(
      NodeDetails.sections(for: item, in: InventedHome.home, values: [:]) == [
        DetailSection(
          title: .identity,
          rows: [
            DetailRow(.name, .text("Maple House")),
            DetailRow(.type, .kind(.home)),
            DetailRow(.uniqueID, .text(InventedHome.homeID.uuidString), isSelectable: true),
          ]
        ),
        DetailSection(
          title: .home,
          rows: [
            DetailRow(.rooms, .text("4")),
            DetailRow(.zones, .text("2")),
            DetailRow(.accessories, .text("4")),
            DetailRow(.users, .text("Alex Example")),
            DetailRow(.primary, .flag(true)),
          ]
        ),
      ]
    )
  }

  @Test
  func aHomeWithNoUserShowsADash() throws {
    var home = InventedHome.home
    home.currentUserName = nil
    home.isPrimary = false
    let item = TreeItem(
      id: ItemID.home,
      kind: .home,
      nodeID: InventedHome.homeID,
      name: "Maple House",
      value: nil,
      children: nil
    )

    let sections = NodeDetails.sections(for: item, in: home, values: [:])

    #expect(
      sections.last?.rows.suffix(2) == [DetailRow(.users, .text("—")), DetailRow(.primary, .flag(false))]
    )
  }

  @Test
  func aRoomShowsItsAccessories() throws {
    #expect(
      try sections(of: ItemID.hall) == [
        DetailSection(
          title: .identity,
          rows: [
            DetailRow(.name, .text("Hall")),
            DetailRow(.type, .kind(.room)),
            DetailRow(.uniqueID, .text(InventedHome.hallID.uuidString), isSelectable: true),
          ]
        ),
        DetailSection(title: .room, rows: [DetailRow(.accessories, .text("2"))]),
      ]
    )
  }

  @Test
  func aZoneNamesItsRooms() throws {
    #expect(
      try sections(of: ItemID.downstairs) == [
        DetailSection(
          title: .identity,
          rows: [
            DetailRow(.name, .text("Downstairs")),
            DetailRow(.type, .kind(.zone)),
            DetailRow(.uniqueID, .text(InventedHome.downstairsID.uuidString), isSelectable: true),
          ]
        ),
        DetailSection(
          title: .zone,
          rows: [
            DetailRow(.rooms, .text("2")),
            DetailRow(.room, .text("Hall")),
            DetailRow(.room, .text("Kitchen")),
          ]
        ),
      ]
    )
  }

  @Test
  func anAccessoryShowsItsRoomAndFlags() throws {
    #expect(
      try sections(of: ItemID.frontDoorLock) == [
        DetailSection(
          title: .identity,
          rows: [
            DetailRow(.name, .text("Front Door Lock")),
            DetailRow(.type, .kind(.accessory)),
            DetailRow(.uniqueID, .text(InventedHome.frontDoorLockID.uuidString), isSelectable: true),
          ]
        ),
        DetailSection(
          title: .accessory,
          rows: [
            DetailRow(.manufacturer, .text("—")),
            DetailRow(.model, .text("—")),
            DetailRow(.firmware, .text("—")),
            DetailRow(.category, .text("Door Lock")),
            DetailRow(.room, .text("Hall")),
            DetailRow(.reachable, .flag(false)),
            DetailRow(.bridged, .flag(true)),
            DetailRow(.blocked, .flag(false)),
            DetailRow(.services, .text("1")),
          ]
        ),
      ]
    )
  }

  @Test
  func anAccessoryInNoRoomShowsADash() throws {
    var home = InventedHome.home
    home.accessories[0].roomID = nil

    let sections = try sections(of: ItemID.hallLight, in: home)

    #expect(sections.last?.rows[4] == DetailRow(.room, .text("—")))
    #expect(sections.last?.rows[0] == DetailRow(.manufacturer, .text("Example Lighting")))
  }

  @Test
  func aServiceListsItsCharacteristicsWithValues() throws {
    #expect(
      try sections(of: ItemID.lightbulb) == [
        DetailSection(
          title: .identity,
          rows: [
            DetailRow(.name, .text("Hall Light")),
            DetailRow(.type, .kind(.service)),
            DetailRow(.uniqueID, .text(InventedHome.lightbulbID.uuidString), isSelectable: true),
          ]
        ),
        DetailSection(
          title: .service,
          rows: [
            DetailRow(.type, .text("lightbulb")),
            DetailRow(.typeUUID, .text("public.hap.service.lightbulb"), isSelectable: true),
            DetailRow(.primary, .flag(true)),
            DetailRow(.userInteractive, .flag(true)),
          ]
        ),
        DetailSection(
          title: .characteristics(count: 2),
          rows: [
            DetailRow(.characteristic("Power State"), .text("false"), isSelectable: true),
            DetailRow(.characteristic("Brightness"), .text("80"), isSelectable: true),
          ]
        ),
      ]
    )
  }

  @Test
  func aCharacteristicWithNoValueShowsADash() throws {
    let sections = try sections(of: ItemID.lockMechanism)

    #expect(
      sections.last
        == DetailSection(
          title: .characteristics(count: 1),
          rows: [DetailRow(.characteristic("Lock Current State"), .text("—"), isSelectable: true)]
        )
    )
  }

  @Test
  func aCharacteristicShowsMetadataAndPermissions() throws {
    #expect(
      try sections(of: ItemID.currentTemperature) == [
        DetailSection(
          title: .identity,
          rows: [
            DetailRow(.name, .text("Current Temperature")),
            DetailRow(.type, .kind(.characteristic)),
            DetailRow(.uniqueID, .text(InventedHome.currentTemperatureID.uuidString), isSelectable: true),
          ]
        ),
        DetailSection(
          title: .characteristic,
          rows: [
            DetailRow(
              .typeUUID,
              .text("public.hap.characteristic.temperature.current"),
              isSelectable: true
            ),
            DetailRow(.value, .text("21.5"), isSelectable: true),
          ]
        ),
        DetailSection(
          title: .metadata,
          rows: [
            DetailRow(.format, .text("float")),
            DetailRow(.units, .text("celsius")),
            DetailRow(.minimum, .text("0.0")),
            DetailRow(.maximum, .text("100.0")),
            DetailRow(.step, .text("0.1")),
            DetailRow(.description, .text("Room temperature")),
          ]
        ),
        DetailSection(
          title: .permissions,
          rows: [
            DetailRow(.read, .flag(true)),
            DetailRow(.write, .flag(false)),
            DetailRow(.notify, .flag(true)),
            DetailRow(.hidden, .flag(false)),
          ]
        ),
      ]
    )
  }

  @Test
  func metadataShowsOnlyTheRowsWithAValue() throws {
    var home = InventedHome.home
    home.accessories[1].services[0].characteristics[0].metadata = CharacteristicMetadata(
      format: nil,
      units: nil,
      manufacturerDescription: nil,
      minimumValue: nil,
      maximumValue: nil,
      stepValue: nil,
      maxLength: 64
    )

    let sections = try sections(of: ItemID.currentTemperature, in: home)

    #expect(sections[2] == DetailSection(title: .metadata, rows: [DetailRow(.maxLength, .text("64"))]))
  }

  @Test
  func metadataWithoutValuesHasNoSection() throws {
    let sections = try sections(of: ItemID.lockCurrentState)

    #expect(sections.map(\.title) == [.identity, .characteristic, .permissions])
    #expect(sections[1].rows[1] == DetailRow(.value, .text("—"), isSelectable: true))
  }

  @Test
  func aWatchedValueReplacesTheStoredOne() throws {
    let dimmed = CharacteristicValue(homeKitValue: 30)
    let values = [InventedHome.brightnessID: dimmed]

    let characteristic = try sections(of: ItemID.brightness, values: values)
    let service = try sections(of: ItemID.lightbulb, values: values)

    #expect(characteristic[1].rows[1] == DetailRow(.value, .text("30"), isSelectable: true))
    #expect(service[2].rows[1] == DetailRow(.characteristic("Brightness"), .text("30"), isSelectable: true))
  }

  @Test
  func aServiceWithNoNameShowsItsTypeAsItsName() throws {
    let sections = try sections(of: ItemID.airQualitySensor)

    #expect(sections[0].rows[0] == DetailRow(.name, .text("air-quality")))
    #expect(sections[1].rows[0] == DetailRow(.type, .text("air-quality")))
  }
}
