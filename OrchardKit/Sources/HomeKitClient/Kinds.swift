// The kinds of services and characteristics that Comfort Zone uses, so that
// an applet finds its devices without HomeKit's constants. The live backend
// sets each kind from HomeKit's constant, and `nil` for every other type.

/// The kind of a ``Service``.
public enum ServiceKind: Equatable, Hashable, Sendable {
  case thermostat
  case fan
  case ventilationFan
  case `switch`
  case lightbulb
  case valve
  case lockMechanism
}

/// The kind of a ``Characteristic``.
public enum CharacteristicKind: Equatable, Hashable, Sendable {
  case powerState
  case active
  case brightness
  case currentTemperature
  case targetTemperature
  case currentHeatingCooling
  case targetHeatingCooling
  case rotationSpeed
  case swingMode
  case targetFanState
  case currentFanState
  case currentLockMechanismState
}
