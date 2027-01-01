import SwiftUI

extension TreeItemKind {
  /// The name of the kind, as the details show it, and as the title of the
  /// section of its fields.
  var title: Text {
    switch self {
    case .home:
      Text(
        "Home",
        bundle: .module,
        comment:
          "HomeKit Browser: a home, as the name of the home menu, as the kind of a node in its details, and as a section of the details."
      )
    case .room:
      Text(
        "Room",
        bundle: .module,
        comment:
          "HomeKit Browser: the kind of a node that is a room, a section of its details, and a row of a zone's details and an accessory's details."
      )
    case .zone:
      Text(
        "Zone",
        bundle: .module,
        comment: "HomeKit Browser: the kind of a node that is a zone, and a section of its details."
      )
    case .accessory:
      Text(
        "Accessory",
        bundle: .module,
        comment: "HomeKit Browser: the kind of a node that is an accessory, and a section of its details."
      )
    case .service:
      Text(
        "Service",
        bundle: .module,
        comment: "HomeKit Browser: the kind of a node that is a service, and a section of its details."
      )
    case .characteristic:
      Text(
        "Characteristic",
        bundle: .module,
        comment: "HomeKit Browser: the kind of a node that is a characteristic, and a section of its details."
      )
    }
  }
}
