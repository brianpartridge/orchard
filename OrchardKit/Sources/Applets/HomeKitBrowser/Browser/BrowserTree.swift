import Foundation
import HomeKitClient

/// The tree of a home: its rooms and zones, then accessories, services and
/// characteristics. Each level is in display name order.
enum BrowserTree {
  /// The rows under the home, which is the title and not a row.
  static func items(for home: Home) -> [TreeItem] {
    let homePath = component(.home, home.id)
    let accessories = Dictionary(
      home.accessories.map { ($0.id, $0) },
      uniquingKeysWith: { first, _ in first }
    )
    let rooms = Dictionary(home.rooms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    let roomItems = home.rooms.map { item(for: $0, under: homePath, accessories: accessories) }
    let zoneItems = home.zones.map { zone in
      let path = "\(homePath)/\(component(.zone, zone.id))"
      return TreeItem(
        id: path,
        kind: .zone,
        nodeID: zone.id,
        name: zone.name,
        value: nil,
        children: children(
          zone.roomIDs.compactMap { rooms[$0] }.map { item(for: $0, under: path, accessories: accessories) }
        )
      )
    }
    return sorted(roomItems + zoneItems)
  }

  /// The home as an item, over `items`, its rows from ``items(for:)``. The
  /// tree shows the home as its title, but search finds it, and the details
  /// show it.
  static func homeItem(for home: Home, items: [TreeItem]) -> TreeItem {
    TreeItem(
      id: component(.home, home.id),
      kind: .home,
      nodeID: home.id,
      name: home.name,
      value: nil,
      children: items.isEmpty ? nil : items
    )
  }

  /// The item with `id` in `items` or under them, found by its path.
  static func item(withID id: TreeItem.ID, in items: [TreeItem]) -> TreeItem? {
    for item in items {
      if item.id == id { return item }
      if id.hasPrefix(item.id + "/") { return self.item(withID: id, in: item.children ?? []) }
    }
    return nil
  }

  /// The part of a service type after its last full stop, as the old app
  /// shows a service with no name.
  static func friendlyType(of serviceType: String) -> String {
    serviceType.split(separator: ".").last.map(String.init) ?? serviceType
  }

  private static func item(for room: Room, under parent: String, accessories: [UUID: Accessory]) -> TreeItem {
    let path = "\(parent)/\(component(.room, room.id))"
    return TreeItem(
      id: path,
      kind: .room,
      nodeID: room.id,
      name: room.name,
      value: nil,
      children: children(room.accessoryIDs.compactMap { accessories[$0] }.map { item(for: $0, under: path) })
    )
  }

  private static func item(for accessory: Accessory, under parent: String) -> TreeItem {
    let path = "\(parent)/\(component(.accessory, accessory.id))"
    return TreeItem(
      id: path,
      kind: .accessory,
      nodeID: accessory.id,
      name: accessory.name,
      value: nil,
      children: children(accessory.services.map { item(for: $0, under: path) })
    )
  }

  private static func item(for service: Service, under parent: String) -> TreeItem {
    let path = "\(parent)/\(component(.service, service.id))"
    return TreeItem(
      id: path,
      kind: .service,
      nodeID: service.id,
      name: service.name.isEmpty ? friendlyType(of: service.serviceType) : service.name,
      value: nil,
      children: children(
        service.characteristics.map { characteristic in
          TreeItem(
            id: "\(path)/\(component(.characteristic, characteristic.id))",
            kind: .characteristic,
            nodeID: characteristic.id,
            name: characteristic.localizedDescription,
            value: characteristic.value,
            children: nil
          )
        }
      )
    )
  }

  private static func component(_ kind: TreeItemKind, _ id: UUID) -> String {
    "\(kind.rawValue)-\(id.uuidString)"
  }

  private static func children(_ items: [TreeItem]) -> [TreeItem]? {
    items.isEmpty ? nil : sorted(items)
  }

  /// By display name, then by kind, then by id, so equal names keep one order.
  private static func sorted(_ items: [TreeItem]) -> [TreeItem] {
    items.sorted { lhs, rhs in
      switch lhs.name.localizedStandardCompare(rhs.name) {
      case .orderedAscending: true
      case .orderedDescending: false
      case .orderedSame:
        lhs.kind != rhs.kind ? lhs.kind < rhs.kind : lhs.nodeID.uuidString < rhs.nodeID.uuidString
      }
    }
  }
}
