import Dependencies
import Foundation
import HomeKitClient
import Testing

@testable import ComfortZoneApplet

@Suite struct ClimatePlanTests {
  typealias A = InventedHome.AccessoryID
  typealias C = InventedHome.CharacteristicID
  typealias R = InventedHome.RoomID
  typealias Z = ClimateTestZones

  /// A write, by its characteristic and its value.
  struct Step: Equatable, CustomStringConvertible {
    var id: UUID
    var value: CharacteristicWrite

    init(_ id: UUID, _ value: CharacteristicWrite) {
      self.id = id
      self.value = value
    }

    var description: String { "\(id.uuidString.suffix(4)) \(value)" }
  }

  /// The writes of a room, by their characteristics and values.
  struct RoomSteps: Equatable {
    var id: UUID
    var steps: [Step]

    init(_ id: UUID, _ steps: [Step]) {
      self.id = id
      self.steps = steps
    }
  }

  /// Settings that differ from every default, so each value shows where it
  /// goes.
  let settings = ClimateSettings(
    primaryTemperature: 23,
    secondaryTemperature: 19,
    fanSpeed: .high,
    oscillates: true
  )

  func plan(
    _ configuration: ClimateConfiguration,
    _ zoneID: UUID,
    settings: ClimateSettings? = nil
  ) throws -> [RoomWrites] {
    ClimatePlan.writes(
      for: configuration,
      settings: settings ?? self.settings,
      accessories: ClimateClassifier.accessories(in: try InventedHome.zone(zoneID))
    )
  }

  func steps(_ rooms: [RoomWrites]) -> [RoomSteps] {
    rooms.map { RoomSteps($0.roomID, $0.writes.map { Step($0.characteristicID, $0.value) }) }
  }

  func ids(_ rooms: [RoomWrites]) -> Set<UUID> {
    Set(rooms.flatMap(\.writes).map(\.characteristicID))
  }

  /// Downstairs: the lounge heat pump and its switch, the kitchen radiator,
  /// and the hall heat pump of two accessories and its switch.
  var downstairs: UUID { InventedHome.ZoneID.downstairs }
  /// Upstairs: the bedroom fan alone, the study radiator and the desk fan alone.
  var upstairs: UUID { InventedHome.ZoneID.upstairs }

  // MARK: - The spec's climate table

  @Test func allOffTurnsEveryAccessoryOff() throws {
    #expect(
      steps(try plan(.allOff, downstairs)) == [
        RoomSteps(R.lounge, [Step(C.loungeTargetHeatingCooling, .int(0)), Step(C.loungeActive, .int(0))]),
        RoomSteps(R.kitchen, [Step(C.kitchenTargetHeatingCooling, .int(0))]),
        RoomSteps(R.hall, [Step(C.hallTargetHeatingCooling, .int(0)), Step(C.hallFanPower, .bool(false))]),
      ]
    )
    #expect(
      steps(try plan(.allOff, upstairs)) == [
        RoomSteps(R.bedroom, [Step(C.bedroomFanPower, .bool(false))]),
        RoomSteps(R.study, [Step(C.studyTargetHeatingCooling, .int(0)), Step(C.deskFanActive, .int(0))]),
      ]
    )
  }

  @Test func fansOnlyRunsTheFansAndStopsTheRadiators() throws {
    #expect(
      steps(try plan(.fansOnly, downstairs)) == [
        RoomSteps(
          R.lounge,
          [
            Step(C.loungeFanModePower, .bool(true)),
            Step(C.loungeRotationSpeed, .double(100)),
            Step(C.loungeSwingMode, .int(1)),
          ]
        ),
        RoomSteps(R.kitchen, [Step(C.kitchenTargetHeatingCooling, .int(0))]),
        RoomSteps(
          R.hall,
          [Step(C.fanOnlyModePower, .bool(true)), Step(C.hallFanRotationSpeed, .double(100))]
        ),
      ]
    )
    #expect(
      steps(try plan(.fansOnly, upstairs)) == [
        RoomSteps(
          R.bedroom,
          [
            Step(C.bedroomFanPower, .bool(true)),
            Step(C.bedroomFanRotationSpeed, .double(100)),
            Step(C.bedroomFanSwingMode, .int(1)),
          ]
        ),
        RoomSteps(
          R.study,
          [
            Step(C.studyTargetHeatingCooling, .int(0)),
            Step(C.deskFanActive, .int(1)),
            Step(C.deskFanRotationSpeed, .double(100)),
          ]
        ),
      ]
    )
  }

  @Test func coolCoolsHeatPumpsAndLeavesFansAlone() throws {
    #expect(
      steps(try plan(.cool, downstairs)) == [
        RoomSteps(
          R.lounge,
          [
            Step(C.loungeTargetHeatingCooling, .int(2)),
            Step(C.loungeTargetTemperature, .double(23)),
            Step(C.loungeTargetFanState, .int(0)),
            Step(C.loungeActive, .int(1)),
            Step(C.loungeRotationSpeed, .double(100)),
            Step(C.loungeSwingMode, .int(1)),
          ]
        ),
        RoomSteps(R.kitchen, [Step(C.kitchenTargetHeatingCooling, .int(0))]),
        RoomSteps(
          R.hall,
          [
            Step(C.hallTargetHeatingCooling, .int(2)),
            Step(C.hallTargetTemperature, .double(23)),
            Step(C.hallFanPower, .bool(true)),
            Step(C.hallFanRotationSpeed, .double(100)),
          ]
        ),
      ]
    )
    // The bedroom has only a fan alone, so it has no writes.
    #expect(
      steps(try plan(.cool, upstairs)) == [
        RoomSteps(R.study, [Step(C.studyTargetHeatingCooling, .int(0))])
      ]
    )
  }

  @Test func heatOilHeatsRadiatorsAndStopsHeatPumps() throws {
    #expect(
      steps(try plan(.heatOil, downstairs)) == [
        RoomSteps(R.lounge, [Step(C.loungeTargetHeatingCooling, .int(0)), Step(C.loungeActive, .int(0))]),
        RoomSteps(
          R.kitchen,
          [Step(C.kitchenTargetHeatingCooling, .int(1)), Step(C.kitchenTargetTemperature, .double(23))]
        ),
        RoomSteps(R.hall, [Step(C.hallTargetHeatingCooling, .int(0)), Step(C.hallFanPower, .bool(false))]),
      ]
    )
    #expect(
      steps(try plan(.heatOil, upstairs)) == [
        RoomSteps(R.bedroom, [Step(C.bedroomFanPower, .bool(false))]),
        RoomSteps(
          R.study,
          [
            Step(C.studyTargetHeatingCooling, .int(1)),
            Step(C.studyTargetTemperature, .double(23)),
            Step(C.deskFanActive, .int(0)),
          ]
        ),
      ]
    )
  }

  @Test func heatElectricHeatsHeatPumpsAndStopsRadiators() throws {
    #expect(
      steps(try plan(.heatElectric, downstairs)) == [
        RoomSteps(
          R.lounge,
          [
            Step(C.loungeTargetHeatingCooling, .int(1)),
            Step(C.loungeTargetTemperature, .double(23)),
            Step(C.loungeTargetFanState, .int(0)),
            Step(C.loungeActive, .int(1)),
            Step(C.loungeRotationSpeed, .double(100)),
            Step(C.loungeSwingMode, .int(1)),
          ]
        ),
        RoomSteps(R.kitchen, [Step(C.kitchenTargetHeatingCooling, .int(0))]),
        RoomSteps(
          R.hall,
          [
            Step(C.hallTargetHeatingCooling, .int(1)),
            Step(C.hallTargetTemperature, .double(23)),
            Step(C.hallFanPower, .bool(true)),
            Step(C.hallFanRotationSpeed, .double(100)),
          ]
        ),
      ]
    )
    #expect(
      steps(try plan(.heatElectric, upstairs)) == [
        RoomSteps(R.study, [Step(C.studyTargetHeatingCooling, .int(0))])
      ]
    )
  }

  @Test func heatBothGivesEachItsOwnTarget() throws {
    #expect(
      steps(try plan(.heatBoth, downstairs)) == [
        RoomSteps(
          R.lounge,
          [
            Step(C.loungeTargetHeatingCooling, .int(1)),
            Step(C.loungeTargetTemperature, .double(23)),
            Step(C.loungeTargetFanState, .int(0)),
            Step(C.loungeActive, .int(1)),
            Step(C.loungeRotationSpeed, .double(100)),
            Step(C.loungeSwingMode, .int(1)),
          ]
        ),
        RoomSteps(
          R.kitchen,
          [Step(C.kitchenTargetHeatingCooling, .int(1)), Step(C.kitchenTargetTemperature, .double(19))]
        ),
        RoomSteps(
          R.hall,
          [
            Step(C.hallTargetHeatingCooling, .int(1)),
            Step(C.hallTargetTemperature, .double(23)),
            Step(C.hallFanPower, .bool(true)),
            Step(C.hallFanRotationSpeed, .double(100)),
          ]
        ),
      ]
    )
    #expect(
      steps(try plan(.heatBoth, upstairs)) == [
        RoomSteps(
          R.study,
          [Step(C.studyTargetHeatingCooling, .int(1)), Step(C.studyTargetTemperature, .double(19))]
        )
      ]
    )
  }

  @Test func anUnknownConfigurationWritesNothing() throws {
    #expect(try plan(.unknown("dehumidify"), downstairs).isEmpty)
    #expect(steps(try plan(.unknown("allOff"), downstairs)) == steps(try plan(.allOff, downstairs)))
  }

  @Test func anUnknownFanSpeedWritesNothing() throws {
    var unknown = settings
    unknown.fanSpeed = .unknown("turbo")

    for configuration in [ClimateConfiguration.fansOnly, .cool, .heatElectric, .heatBoth] {
      #expect(try plan(configuration, downstairs, settings: unknown).isEmpty)
    }
    // A configuration with no fan does not read the speed.
    #expect(steps(try plan(.heatOil, downstairs, settings: unknown)) == steps(try plan(.heatOil, downstairs)))
    #expect(steps(try plan(.allOff, downstairs, settings: unknown)) == steps(try plan(.allOff, downstairs)))
    #expect(FanSpeed.unknown("turbo").rotationSpeedPercent == nil)
  }

  // MARK: - The rules from real devices

  @Test func turningAThermostatOffWritesOnlyItsMode() throws {
    // Each plan, with the targets of the thermostats that it turns off.
    let offs: [([RoomWrites], Set<UUID>)] = [
      (
        try plan(.allOff, downstairs),
        [C.loungeTargetTemperature, C.kitchenTargetTemperature, C.hallTargetTemperature]
      ),
      (try plan(.allOff, upstairs), [C.studyTargetTemperature]),
      (try plan(.heatOil, downstairs), [C.loungeTargetTemperature, C.hallTargetTemperature]),
      (try plan(.heatElectric, downstairs), [C.kitchenTargetTemperature]),
      (try plan(.cool, upstairs), [C.studyTargetTemperature]),
    ]

    for (rooms, targets) in offs {
      #expect(ids(rooms).isDisjoint(with: targets))
    }
    #expect(
      steps(try plan(.heatElectric, downstairs))[1].steps == [Step(C.kitchenTargetHeatingCooling, .int(0))]
    )
  }

  @Test func fansOnlyWithASwitchLeavesTheThermostatAlone() throws {
    let thermostats: Set = [
      C.loungeTargetHeatingCooling, C.loungeTargetTemperature, C.hallTargetHeatingCooling,
      C.hallTargetTemperature,
    ]
    let rooms = try plan(.fansOnly, downstairs)

    #expect(ids(rooms).isDisjoint(with: thermostats))
    #expect(ids(rooms).isSuperset(of: [C.loungeFanModePower, C.fanOnlyModePower]))
  }

  @Test func fansOnlyWithoutASwitchStopsTheThermostatThenRunsTheFan() throws {
    // A heat pump on one accessory with no switch in its room: its
    // thermostat is 501 and 502, and its fan 511 to 514.
    let heatPump = InventedHome.accessory(
      UUID(50),
      "Wall Unit",
      room: nil,
      services: [
        Z.service(500, .thermostat, [.targetHeatingCooling, .targetTemperature]),
        Z.service(510, .fan, [.targetFanState, .powerState, .rotationSpeed, .swingMode]),
      ]
    )
    let rooms = ClimatePlan.writes(
      for: .fansOnly,
      settings: ClimateSettings(fanSpeed: .low, oscillates: false),
      accessories: try Z.accessories([heatPump])
    )

    #expect(
      rooms.flatMap(\.writes).map { Step($0.characteristicID, $0.value) } == [
        Step(UUID(501), .int(0)),
        Step(UUID(511), .int(0)),
        Step(UUID(512), .bool(true)),
        Step(UUID(513), .double(33)),
        Step(UUID(514), .int(0)),
      ]
    )
  }

  @Test func allOffNeverWritesTheFanModeSwitch() throws {
    let switches: Set = [C.loungeFanModePower, C.fanOnlyModePower]

    for configuration in [ClimateConfiguration.allOff, .heatOil] {
      #expect(ids(try plan(configuration, downstairs)).isDisjoint(with: switches))
    }
  }

  @Test func aFanGetsItsModeBeforeItsPowerAndSpeed() throws {
    // The fan lists its target fan state last: 511 active, 512 rotation
    // speed, 513 power state, 514 target fan state.
    let heatPump = InventedHome.accessory(
      UUID(50),
      "Wall Unit",
      room: nil,
      services: [
        Z.service(500, .thermostat, [.targetHeatingCooling]),
        Z.service(510, .fan, [.active, .rotationSpeed, .powerState, .targetFanState]),
      ]
    )
    let rooms = ClimatePlan.writes(
      for: .cool,
      settings: ClimateSettings(fanSpeed: .medium),
      accessories: try Z.accessories([heatPump])
    )

    #expect(
      rooms.flatMap(\.writes).map { Step($0.characteristicID, $0.value) } == [
        Step(UUID(501), .int(2)),
        Step(UUID(514), .int(0)),
        Step(UUID(511), .int(1)),
        Step(UUID(512), .double(66)),
        Step(UUID(513), .bool(true)),
      ]
    )
  }

  @Test func autoWritesNoSpeed() throws {
    let auto = ClimateSettings(primaryTemperature: 23, fanSpeed: .auto, oscillates: false)
    let speeds: Set = [C.loungeRotationSpeed, C.hallFanRotationSpeed]

    for configuration in [ClimateConfiguration.cool, .heatElectric, .heatBoth, .fansOnly] {
      #expect(ids(try plan(configuration, downstairs, settings: auto)).isDisjoint(with: speeds))
    }
    // Auto sets the target fan state to 1.
    #expect(
      steps(try plan(.cool, downstairs, settings: auto)).first?.steps == [
        Step(C.loungeTargetHeatingCooling, .int(2)),
        Step(C.loungeTargetTemperature, .double(23)),
        Step(C.loungeTargetFanState, .int(1)),
        Step(C.loungeActive, .int(1)),
        Step(C.loungeSwingMode, .int(0)),
      ]
    )
  }

  @Test func aMissingCharacteristicIsSkipped() throws {
    // A radiator with no target temperature (501 is its mode), a fan with
    // only a speed (511), and a heat pump with no mode (5201 is its target)
    // whose fan has only a speed (5301) and whose switch has no power state.
    let heatPump = InventedHome.accessory(
      UUID(52),
      "Wall Unit",
      room: nil,
      services: [
        Z.service(5200, .thermostat, [.targetTemperature]),
        Z.service(5300, .fan, [.rotationSpeed]),
      ]
    )
    let accessories = try Z.accessories([
      Z.thermostat(50, "Radiator", characteristics: [.targetHeatingCooling]),
      Z.fan(51, "Ceiling Fan", characteristics: [.rotationSpeed]),
      heatPump,
      Z.accessory(53, "Wall Unit Fan Mode", .switch, [.active]),
    ])
    func flat(_ configuration: ClimateConfiguration) -> [Step] {
      ClimatePlan.writes(for: configuration, settings: settings, accessories: accessories)
        .flatMap(\.writes)
        .map { Step($0.characteristicID, $0.value) }
    }

    #expect(accessories.map(\.kind) == [.heatPump, .radiator, .fan])
    #expect(accessories.first?.fanModeSwitch?.id == UUID(530))
    #expect(flat(.heatOil) == [Step(UUID(501), .int(1))])
    #expect(flat(.allOff) == [Step(UUID(501), .int(0))])
    // The switch has no power state, so the heat pump gets only its speed.
    #expect(
      flat(.fansOnly) == [
        Step(UUID(5301), .double(100)), Step(UUID(501), .int(0)), Step(UUID(511), .double(100)),
      ]
    )
  }

  @Test func writesAreGroupedByRoomInOrder() throws {
    let rooms = try plan(.allOff, upstairs)

    #expect(rooms.map(\.roomID) == [R.bedroom, R.study])
    #expect(rooms.last?.writes.map(\.accessoryID) == [A.studyRadiator, A.deskFan])
    #expect(rooms.last?.writes.map(\.accessoryDisplayName) == ["Study - Study Radiator", "Study - Desk Fan"])
    #expect(try plan(.allOff, downstairs).map(\.roomID) == [R.lounge, R.kitchen, R.hall])
    // A heat pump of two accessories names its writes by the thermostat.
    #expect(
      try plan(.allOff, downstairs).last?.writes.map(\.accessoryID) == [A.hallMiniSplit, A.hallMiniSplit]
    )
  }
}
