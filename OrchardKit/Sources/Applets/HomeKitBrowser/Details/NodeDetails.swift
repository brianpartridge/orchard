import Foundation
import HomeKitClient

/// The title of a section of a node's details. The view gives each one its
/// words.
enum DetailTitle: Hashable, Sendable {
  case identity
  case home
  case room
  case zone
  case accessory
  case service
  /// The characteristics of a service, with their number.
  case characteristics(count: Int)
  case characteristic
  case metadata
  case permissions
}

/// The label of a row of a node's details. The view gives each one its words.
enum DetailLabel: Hashable, Sendable {
  case name
  case type
  case uniqueID
  case rooms
  case zones
  case accessories
  case users
  case primary
  case room
  case manufacturer
  case model
  case firmware
  case category
  case reachable
  case bridged
  case blocked
  case services
  case typeUUID
  case userInteractive
  case value
  case format
  case units
  case minimum
  case maximum
  case step
  case maxLength
  case description
  case read
  case write
  case notify
  case hidden
  /// A characteristic of a service, by its name from HomeKit.
  case characteristic(String)
}

/// The value of a row of a node's details.
enum DetailValue: Equatable, Sendable {
  /// Text from HomeKit, a number, or "—" for a missing value.
  case text(String)
  /// "Yes" or "No".
  case flag(Bool)
  /// The name of a kind of node.
  case kind(TreeItemKind)

  /// A value that is missing.
  static let missing = DetailValue.text("—")

  /// `text`, or ``missing`` when it is `nil`.
  static func textOrMissing(_ text: String?) -> DetailValue {
    text.map { .text($0) } ?? missing
  }
}

/// One row of a node's details.
struct DetailRow: Equatable, Sendable {
  let label: DetailLabel
  let value: DetailValue
  /// Whether the value can be selected and copied.
  let isSelectable: Bool

  init(_ label: DetailLabel, _ value: DetailValue, isSelectable: Bool = false) {
    self.label = label
    self.value = value
    self.isSelectable = isSelectable
  }
}

/// One section of a node's details.
struct DetailSection: Equatable, Identifiable, Sendable {
  let title: DetailTitle
  let rows: [DetailRow]

  /// No node has two sections with one title.
  var id: DetailTitle { title }
}

/// The details of each kind of node, as the old app's two lists, joined.
enum NodeDetails {
  /// The sections of `item` in `home`: Identity first, then the fields of its
  /// kind. A characteristic's value is the newest one in `values`, else the
  /// one HomeKit gave with the home, else "—".
  static func sections(
    for item: TreeItem,
    in home: Home,
    values: [UUID: CharacteristicValue]
  ) -> [DetailSection] {
    let identity = DetailSection(
      title: .identity,
      rows: [
        DetailRow(.name, .text(item.name)),
        DetailRow(.type, .kind(item.kind)),
        DetailRow(.uniqueID, .text(item.nodeID.uuidString), isSelectable: true),
      ]
    )
    return [identity] + kindSections(for: item, in: home, values: values)
  }

  private static func kindSections(
    for item: TreeItem,
    in home: Home,
    values: [UUID: CharacteristicValue]
  ) -> [DetailSection] {
    let id = item.nodeID
    switch item.kind {
    case .home:
      return home.id == id ? sections(for: home) : []
    case .room:
      return home.rooms.first { $0.id == id }.map(sections(for:)) ?? []
    case .zone:
      return home.zones.first { $0.id == id }.map { sections(for: $0, in: home) } ?? []
    case .accessory:
      return home.accessories.first { $0.id == id }.map { sections(for: $0, in: home) } ?? []
    case .service:
      let services = home.accessories.lazy.flatMap(\.services)
      return services.first { $0.id == id }.map { sections(for: $0, values: values) } ?? []
    case .characteristic:
      let characteristics = home.accessories.lazy.flatMap(\.services).flatMap(\.characteristics)
      return characteristics.first { $0.id == id }.map { sections(for: $0, values: values) } ?? []
    }
  }

  private static func sections(for home: Home) -> [DetailSection] {
    [
      DetailSection(
        title: .home,
        rows: [
          DetailRow(.rooms, count(home.rooms)),
          DetailRow(.zones, count(home.zones)),
          DetailRow(.accessories, count(home.accessories)),
          DetailRow(.users, .textOrMissing(home.currentUserName)),
          DetailRow(.primary, .flag(home.isPrimary)),
        ]
      )
    ]
  }

  private static func sections(for room: Room) -> [DetailSection] {
    [DetailSection(title: .room, rows: [DetailRow(.accessories, count(room.accessoryIDs))])]
  }

  private static func sections(for zone: Zone, in home: Home) -> [DetailSection] {
    let names = zone.roomIDs
      .compactMap { id in home.rooms.first { $0.id == id }?.name }
      .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    return [
      DetailSection(
        title: .zone,
        rows: [DetailRow(.rooms, count(names))] + names.map { DetailRow(.room, .text($0)) }
      )
    ]
  }

  private static func sections(for accessory: Accessory, in home: Home) -> [DetailSection] {
    let room = accessory.roomID.flatMap { id in home.rooms.first { $0.id == id } }
    return [
      DetailSection(
        title: .accessory,
        rows: [
          DetailRow(.manufacturer, .textOrMissing(accessory.manufacturer)),
          DetailRow(.model, .textOrMissing(accessory.model)),
          DetailRow(.firmware, .textOrMissing(accessory.firmwareVersion)),
          DetailRow(.category, .text(accessory.category)),
          DetailRow(.room, .textOrMissing(room?.name)),
          DetailRow(.reachable, .flag(accessory.isReachable)),
          DetailRow(.bridged, .flag(accessory.isBridged)),
          DetailRow(.blocked, .flag(accessory.isBlocked)),
          DetailRow(.services, count(accessory.services)),
        ]
      )
    ]
  }

  private static func sections(
    for service: Service,
    values: [UUID: CharacteristicValue]
  ) -> [DetailSection] {
    [
      DetailSection(
        title: .service,
        rows: [
          DetailRow(.type, .text(BrowserTree.friendlyType(of: service.serviceType))),
          DetailRow(.typeUUID, .text(service.serviceType), isSelectable: true),
          DetailRow(.primary, .flag(service.isPrimary)),
          DetailRow(.userInteractive, .flag(service.isUserInteractive)),
        ]
      ),
      DetailSection(
        title: .characteristics(count: service.characteristics.count),
        rows: service.characteristics.map { characteristic in
          DetailRow(
            .characteristic(characteristic.localizedDescription),
            value(of: characteristic, values: values),
            isSelectable: true
          )
        }
      ),
    ]
  }

  private static func sections(
    for characteristic: Characteristic,
    values: [UUID: CharacteristicValue]
  ) -> [DetailSection] {
    let metadata = characteristic.metadata
    // Swift's text of each number, such as `10.0`, as the old snapshot view shows it.
    let metadataRows: [DetailRow] = [
      metadata.format.map { DetailRow(.format, .text($0)) },
      metadata.units.map { DetailRow(.units, .text($0)) },
      metadata.minimumValue.map { DetailRow(.minimum, .text(String(describing: $0))) },
      metadata.maximumValue.map { DetailRow(.maximum, .text(String(describing: $0))) },
      metadata.stepValue.map { DetailRow(.step, .text(String(describing: $0))) },
      metadata.maxLength.map { DetailRow(.maxLength, .text(String(describing: $0))) },
      metadata.manufacturerDescription.map { DetailRow(.description, .text($0)) },
    ].compactMap { $0 }
    let properties = characteristic.properties
    return [
      DetailSection(
        title: .characteristic,
        rows: [
          DetailRow(.typeUUID, .text(characteristic.characteristicType), isSelectable: true),
          DetailRow(.value, value(of: characteristic, values: values), isSelectable: true),
        ]
      )
    ]
      + (metadataRows.isEmpty ? [] : [DetailSection(title: .metadata, rows: metadataRows)])
      + [
        DetailSection(
          title: .permissions,
          rows: [
            DetailRow(.read, .flag(properties.isReadable)),
            DetailRow(.write, .flag(properties.isWritable)),
            DetailRow(.notify, .flag(properties.supportsEventNotification)),
            DetailRow(.hidden, .flag(properties.isHidden)),
          ]
        )
      ]
  }

  private static func value(
    of characteristic: Characteristic,
    values: [UUID: CharacteristicValue]
  ) -> DetailValue {
    .textOrMissing((values[characteristic.id] ?? characteristic.value)?.text)
  }

  private static func count(_ items: [some Any]) -> DetailValue {
    .text(String(items.count))
  }
}
