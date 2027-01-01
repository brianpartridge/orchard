import Foundation
import HomeKitClient

/// The newest value of each characteristic that a watch gave, by id.
typealias CharacteristicValues = [UUID: CharacteristicValue]

extension Characteristic {
  /// The newest value from a watch, else the value in the home, as a number.
  /// A Boolean is 1 or 0.
  func number(in values: CharacteristicValues) -> Double? {
    (values[id] ?? value)?.number
  }

  /// The value as a Boolean: any number but 0 is true, as `NSNumber.boolValue`.
  func bool(in values: CharacteristicValues) -> Bool? {
    number(in: values).map { $0 != 0 }
  }

  /// The value as a whole number, cut toward zero, as `NSNumber.intValue`.
  func int(in values: CharacteristicValues) -> Int? {
    guard let number = number(in: values), number.isFinite else { return nil }
    return Int(exactly: number.rounded(.towardZero))
  }
}

extension Service {
  /// The first characteristic of `kind`, in the service's order.
  func characteristic(_ kind: CharacteristicKind) -> Characteristic? {
    characteristics.first { $0.kind == kind }
  }

  /// Whether the service is a fan or a ventilation fan.
  var isFan: Bool {
    kind == .fan || kind == .ventilationFan
  }

  /// Whether a fan runs: the first power state or active with a value, or
  /// current fan state 2 (blowing), in the service's order. `nil` with no
  /// value yet.
  func fanIsOn(in values: CharacteristicValues) -> Bool? {
    for characteristic in characteristics {
      switch characteristic.kind {
      case .powerState, .active:
        if let isOn = characteristic.bool(in: values) { return isOn }
      case .currentFanState:
        if let state = characteristic.int(in: values) { return state == 2 }
      default:
        continue
      }
    }
    return nil
  }
}
