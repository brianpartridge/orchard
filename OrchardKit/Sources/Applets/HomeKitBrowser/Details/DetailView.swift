import SwiftUI

/// The details of a node: a form with one section for each
/// ``DetailSection``, and a row for each ``DetailRow``.
struct DetailView: View {
  let title: String
  let sections: [DetailSection]

  var body: some View {
    Form {
      ForEach(sections) { section in
        Section {
          ForEach(section.rows.indices, id: \.self) { index in
            DetailRowView(row: section.rows[index])
          }
        } header: {
          section.title.text
        }
      }
    }
    .navigationTitle(title)
  }
}

/// A label with its value. A value that can be copied can be selected.
private struct DetailRowView: View {
  let row: DetailRow

  var body: some View {
    LabeledContent {
      if row.isSelectable {
        value.textSelection(.enabled)
      } else {
        value
      }
    } label: {
      row.label.text
    }
  }

  private var value: some View {
    row.value.text
      .foregroundStyle(.secondary)
      .multilineTextAlignment(.trailing)
  }
}

extension DetailTitle {
  fileprivate var text: Text {
    switch self {
    case .identity:
      Text(
        "Identity",
        bundle: .module,
        comment: "HomeKit Browser: the section of a node's name, kind and id."
      )
    case .home: TreeItemKind.home.title
    case .room: TreeItemKind.room.title
    case .zone: TreeItemKind.zone.title
    case .accessory: TreeItemKind.accessory.title
    case .service: TreeItemKind.service.title
    case .characteristics(let count):
      Text(
        "Characteristics (\(count))",
        bundle: .module,
        comment: "HomeKit Browser: the section of a service's characteristics, with their number."
      )
    case .characteristic: TreeItemKind.characteristic.title
    case .metadata:
      Text(
        "Metadata",
        bundle: .module,
        comment: "HomeKit Browser: the section of what HomeKit says about a characteristic's values."
      )
    case .permissions:
      Text(
        "Permissions",
        bundle: .module,
        comment: "HomeKit Browser: the section of what can be done with a characteristic."
      )
    }
  }
}

extension DetailLabel {
  fileprivate var text: Text {
    switch self {
    case .name:
      Text("Name", bundle: .module, comment: "HomeKit Browser: the label of a node's name in its details.")
    case .type:
      Text(
        "Type",
        bundle: .module,
        comment: "HomeKit Browser: the label of a node's kind, or of a service's type, in its details."
      )
    case .uniqueID:
      Text("Unique ID", bundle: .module, comment: "HomeKit Browser: the label of a node's id in its details.")
    case .rooms:
      Text("Rooms", bundle: .module, comment: "HomeKit Browser: the label of a number of rooms.")
    case .zones:
      Text("Zones", bundle: .module, comment: "HomeKit Browser: the label of a home's number of zones.")
    case .accessories:
      Text("Accessories", bundle: .module, comment: "HomeKit Browser: the label of a number of accessories.")
    case .users:
      Text(
        "Users",
        bundle: .module,
        comment: "HomeKit Browser: the label of the name of a home's current user."
      )
    case .primary:
      Text(
        "Primary",
        bundle: .module,
        comment: "HomeKit Browser: the label of whether a home, or a service, is the primary one."
      )
    case .room: TreeItemKind.room.title
    case .manufacturer:
      Text(
        "Manufacturer",
        bundle: .module,
        comment: "HomeKit Browser: the label of an accessory's manufacturer."
      )
    case .model:
      Text("Model", bundle: .module, comment: "HomeKit Browser: the label of an accessory's model.")
    case .firmware:
      Text(
        "Firmware",
        bundle: .module,
        comment: "HomeKit Browser: the label of an accessory's firmware version."
      )
    case .category:
      Text("Category", bundle: .module, comment: "HomeKit Browser: the label of an accessory's category.")
    case .reachable:
      Text(
        "Reachable",
        bundle: .module,
        comment: "HomeKit Browser: the label of whether an accessory is reachable."
      )
    case .bridged:
      Text(
        "Bridged",
        bundle: .module,
        comment: "HomeKit Browser: the label of whether an accessory is bridged."
      )
    case .blocked:
      Text(
        "Blocked",
        bundle: .module,
        comment: "HomeKit Browser: the label of whether an accessory is blocked."
      )
    case .services:
      Text(
        "Services",
        bundle: .module,
        comment: "HomeKit Browser: the label of an accessory's number of services."
      )
    case .typeUUID:
      Text(
        "Type UUID",
        bundle: .module,
        comment: "HomeKit Browser: the label of HomeKit's type of a service or a characteristic."
      )
    case .userInteractive:
      Text(
        "User Interactive",
        bundle: .module,
        comment: "HomeKit Browser: the label of whether a service is one that the user works with."
      )
    case .value:
      Text("Value", bundle: .module, comment: "HomeKit Browser: the label of a characteristic's value.")
    case .format:
      Text(
        "Format",
        bundle: .module,
        comment: "HomeKit Browser: the label of the format of a characteristic's value."
      )
    case .units:
      Text(
        "Units",
        bundle: .module,
        comment: "HomeKit Browser: the label of the units of a characteristic's value."
      )
    case .minimum:
      Text(
        "Min",
        bundle: .module,
        comment: "HomeKit Browser: the label of a characteristic's smallest value."
      )
    case .maximum:
      Text("Max", bundle: .module, comment: "HomeKit Browser: the label of a characteristic's largest value.")
    case .step:
      Text(
        "Step",
        bundle: .module,
        comment: "HomeKit Browser: the label of the step between a characteristic's values."
      )
    case .maxLength:
      Text(
        "Max Length",
        bundle: .module,
        comment: "HomeKit Browser: the label of the longest length of a characteristic's value."
      )
    case .description:
      Text(
        "Description",
        bundle: .module,
        comment: "HomeKit Browser: the label of the manufacturer's description of a characteristic."
      )
    case .read:
      Text(
        "Read",
        bundle: .module,
        comment: "HomeKit Browser: the label of whether a characteristic can be read."
      )
    case .write:
      Text(
        "Write",
        bundle: .module,
        comment: "HomeKit Browser: the label of whether a characteristic can be written."
      )
    case .notify:
      Text(
        "Notify",
        bundle: .module,
        comment: "HomeKit Browser: the label of whether a characteristic tells of each change of its value."
      )
    case .hidden:
      Text(
        "Hidden",
        bundle: .module,
        comment: "HomeKit Browser: the label of whether a characteristic is hidden."
      )
    case .characteristic(let name):
      Text(verbatim: name)
    }
  }
}

extension DetailValue {
  fileprivate var text: Text {
    switch self {
    case .text(let text):
      Text(verbatim: text)
    case .flag(true):
      Text("Yes", bundle: .module, comment: "HomeKit Browser: the value of a detail that is true.")
    case .flag(false):
      Text("No", bundle: .module, comment: "HomeKit Browser: the value of a detail that is false.")
    case .kind(let kind):
      kind.title
    }
  }
}
