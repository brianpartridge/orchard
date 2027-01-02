import Dependencies
import Foundation
import HomeKitClient
import Testing

@testable import ComfortZoneApplet

/// "Willow House", the invented home of plan 0003's *Test home*, with fixed
/// ids and the kinds of #252. No name or id here is real. It is not
/// `TestHomes.willow`, the empty home of the root's tests.
///
/// The values in the home are the quiet state: every thermostat is off and
/// idle, every fan is off, the kitchen light and the bedside lamp are on, the
/// pantry light has no value yet, the drip valve is open, the front door is
/// locked, and the side gate is unlocked. A test gives newer values, as a
/// watch would, to make its case.
enum InventedHome {
  static let id = UUID(1000)

  enum ZoneID {
    static let downstairs = UUID(1101)
    static let upstairs = UUID(1102)
    static let garden = UUID(1103)
    static let entry = UUID(1104)
    static let attic = UUID(1105)
  }

  enum RoomID {
    static let lounge = UUID(1201)
    static let kitchen = UUID(1202)
    static let hall = UUID(1203)
    static let bedroom = UUID(1204)
    static let study = UUID(1205)
    static let shed = UUID(1206)
    static let porch = UUID(1207)
    static let loft = UUID(1208)
  }

  enum AccessoryID {
    static let loungeHeatPump = UUID(1301)
    static let loungeHeatPumpFanMode = UUID(1302)
    static let kitchenRadiator = UUID(1303)
    static let kitchenLight = UUID(1304)
    static let pantryLight = UUID(1305)
    static let hallMiniSplit = UUID(1306)
    static let hallMiniSplitFan = UUID(1307)
    static let fanOnlyMode = UUID(1308)
    static let bedroomFan = UUID(1309)
    static let bedsideLamp = UUID(1310)
    static let studyRadiator = UUID(1311)
    static let deskFan = UUID(1312)
    static let dripValve = UUID(1313)
    static let hoseValve = UUID(1314)
    static let frontDoorLock = UUID(1315)
    static let sideGateLock = UUID(1316)
    static let loftSensor = UUID(1317)
  }

  /// The ids of the characteristics, by accessory.
  enum CharacteristicID {
    // Lounge Heat Pump: its thermostat, then its fan.
    static let loungeCurrentTemperature = UUID(1501)
    static let loungeTargetTemperature = UUID(1502)
    static let loungeCurrentHeatingCooling = UUID(1503)
    static let loungeTargetHeatingCooling = UUID(1504)
    static let loungeTargetFanState = UUID(1505)
    static let loungeActive = UUID(1506)
    static let loungeRotationSpeed = UUID(1507)
    static let loungeSwingMode = UUID(1508)
    // Lounge Heat Pump Fan Mode
    static let loungeFanModePower = UUID(1509)
    // Kitchen Radiator
    static let kitchenCurrentTemperature = UUID(1510)
    static let kitchenTargetTemperature = UUID(1511)
    static let kitchenCurrentHeatingCooling = UUID(1512)
    static let kitchenTargetHeatingCooling = UUID(1513)
    // Kitchen Light and Pantry Light
    static let kitchenLightPower = UUID(1514)
    static let kitchenLightBrightness = UUID(1515)
    static let pantryLightPower = UUID(1516)
    // Hall Mini Split, Hall Mini Split Fan and Fan Only Mode
    static let hallCurrentTemperature = UUID(1517)
    static let hallTargetTemperature = UUID(1518)
    static let hallCurrentHeatingCooling = UUID(1519)
    static let hallTargetHeatingCooling = UUID(1520)
    static let hallFanPower = UUID(1521)
    static let hallFanRotationSpeed = UUID(1522)
    static let fanOnlyModePower = UUID(1523)
    // Bedroom Fan and Bedside Lamp
    static let bedroomFanPower = UUID(1524)
    static let bedroomFanRotationSpeed = UUID(1525)
    static let bedroomFanSwingMode = UUID(1526)
    static let bedsideLampPower = UUID(1527)
    static let bedsideLampBrightness = UUID(1528)
    // Study Radiator and Desk Fan
    static let studyCurrentTemperature = UUID(1529)
    static let studyTargetTemperature = UUID(1530)
    static let studyCurrentHeatingCooling = UUID(1531)
    static let studyTargetHeatingCooling = UUID(1532)
    static let deskFanActive = UUID(1533)
    static let deskFanRotationSpeed = UUID(1534)
    // Drip Valve and Hose Valve
    static let dripValveActive = UUID(1535)
    static let hoseValveActive = UUID(1536)
    // Front Door Lock and Side Gate Lock
    static let frontDoorLockState = UUID(1537)
    static let sideGateLockState = UUID(1538)
    // Loft Sensor
    static let loftTemperature = UUID(1539)
  }

  static func home() -> Home {
    typealias C = CharacteristicID
    let loungeHeatPump = accessory(
      AccessoryID.loungeHeatPump,
      "Lounge Heat Pump",
      room: RoomID.lounge,
      services: [
        service(
          1401,
          .thermostat,
          [
            characteristic(C.loungeCurrentTemperature, .currentTemperature, 20),
            characteristic(C.loungeTargetTemperature, .targetTemperature, 21),
            characteristic(C.loungeCurrentHeatingCooling, .currentHeatingCooling, 0),
            characteristic(C.loungeTargetHeatingCooling, .targetHeatingCooling, 0),
          ]
        ),
        service(
          1402,
          .fan,
          [
            characteristic(C.loungeTargetFanState, .targetFanState, 0),
            characteristic(C.loungeActive, .active, 0),
            characteristic(C.loungeRotationSpeed, .rotationSpeed, 0),
            characteristic(C.loungeSwingMode, .swingMode, 0),
          ]
        ),
      ]
    )
    let loungeHeatPumpFanMode = accessory(
      AccessoryID.loungeHeatPumpFanMode,
      "Lounge Heat Pump Fan Mode",
      room: RoomID.lounge,
      services: [service(1403, .switch, [characteristic(C.loungeFanModePower, .powerState, 0)])]
    )
    let kitchenRadiator = accessory(
      AccessoryID.kitchenRadiator,
      "Kitchen Radiator",
      room: RoomID.kitchen,
      services: [
        service(
          1404,
          .thermostat,
          [
            characteristic(C.kitchenCurrentTemperature, .currentTemperature, 18),
            characteristic(C.kitchenTargetTemperature, .targetTemperature, 20),
            characteristic(C.kitchenCurrentHeatingCooling, .currentHeatingCooling, 0),
            characteristic(C.kitchenTargetHeatingCooling, .targetHeatingCooling, 0),
          ]
        )
      ]
    )
    let kitchenLight = accessory(
      AccessoryID.kitchenLight,
      "Kitchen Light",
      room: RoomID.kitchen,
      services: [
        service(
          1405,
          .lightbulb,
          [
            characteristic(C.kitchenLightPower, .powerState, 1),
            characteristic(C.kitchenLightBrightness, .brightness, 80),
          ]
        )
      ]
    )
    let pantryLight = accessory(
      AccessoryID.pantryLight,
      "Pantry Light",
      room: RoomID.kitchen,
      services: [service(1406, .lightbulb, [characteristic(C.pantryLightPower, .powerState, nil)])]
    )
    let hallMiniSplit = accessory(
      AccessoryID.hallMiniSplit,
      "Hall Mini Split",
      room: RoomID.hall,
      services: [
        service(
          1407,
          .thermostat,
          [
            characteristic(C.hallCurrentTemperature, .currentTemperature, 19),
            characteristic(C.hallTargetTemperature, .targetTemperature, 22),
            characteristic(C.hallCurrentHeatingCooling, .currentHeatingCooling, 0),
            characteristic(C.hallTargetHeatingCooling, .targetHeatingCooling, 0),
          ]
        )
      ]
    )
    let hallMiniSplitFan = accessory(
      AccessoryID.hallMiniSplitFan,
      "Hall Mini Split Fan",
      room: RoomID.hall,
      services: [
        service(
          1408,
          .fan,
          [
            characteristic(C.hallFanPower, .powerState, 0),
            characteristic(C.hallFanRotationSpeed, .rotationSpeed, 0),
          ]
        )
      ]
    )
    let fanOnlyMode = accessory(
      AccessoryID.fanOnlyMode,
      "Fan Only Mode",
      room: RoomID.hall,
      services: [service(1409, .switch, [characteristic(C.fanOnlyModePower, .powerState, 0)])]
    )
    let bedroomFan = accessory(
      AccessoryID.bedroomFan,
      "Bedroom Fan",
      room: RoomID.bedroom,
      services: [
        service(
          1410,
          .ventilationFan,
          [
            characteristic(C.bedroomFanPower, .powerState, 0),
            characteristic(C.bedroomFanRotationSpeed, .rotationSpeed, 0),
            characteristic(C.bedroomFanSwingMode, .swingMode, 0),
          ]
        )
      ]
    )
    let bedsideLamp = accessory(
      AccessoryID.bedsideLamp,
      "Bedside Lamp",
      room: RoomID.bedroom,
      services: [
        service(
          1411,
          .lightbulb,
          [
            characteristic(C.bedsideLampPower, .powerState, 1),
            characteristic(C.bedsideLampBrightness, .brightness, 30),
          ]
        )
      ]
    )
    let studyRadiator = accessory(
      AccessoryID.studyRadiator,
      "Study Radiator",
      room: RoomID.study,
      services: [
        service(
          1412,
          .thermostat,
          [
            characteristic(C.studyCurrentTemperature, .currentTemperature, 17),
            characteristic(C.studyTargetTemperature, .targetTemperature, 19),
            characteristic(C.studyCurrentHeatingCooling, .currentHeatingCooling, 0),
            characteristic(C.studyTargetHeatingCooling, .targetHeatingCooling, 0),
          ]
        )
      ]
    )
    let deskFan = accessory(
      AccessoryID.deskFan,
      "Desk Fan",
      room: RoomID.study,
      services: [
        service(
          1413,
          .fan,
          [
            characteristic(C.deskFanActive, .active, 0),
            characteristic(C.deskFanRotationSpeed, .rotationSpeed, 0),
          ]
        )
      ]
    )
    let dripValve = accessory(
      AccessoryID.dripValve,
      "Drip Valve",
      room: RoomID.shed,
      services: [service(1414, .valve, [characteristic(C.dripValveActive, .active, 1)])]
    )
    let hoseValve = accessory(
      AccessoryID.hoseValve,
      "Hose Valve",
      room: RoomID.shed,
      services: [service(1415, .valve, [characteristic(C.hoseValveActive, .active, 0)])]
    )
    let frontDoorLock = accessory(
      AccessoryID.frontDoorLock,
      "Front Door Lock",
      room: RoomID.porch,
      services: [
        service(1416, .lockMechanism, [characteristic(C.frontDoorLockState, .currentLockMechanismState, 1)])
      ]
    )
    let sideGateLock = accessory(
      AccessoryID.sideGateLock,
      "Side Gate Lock",
      room: RoomID.porch,
      services: [
        service(1417, .lockMechanism, [characteristic(C.sideGateLockState, .currentLockMechanismState, 0)])
      ]
    )
    // A temperature sensor is no kind that Comfort Zone uses.
    let loftSensor = accessory(
      AccessoryID.loftSensor,
      "Loft Sensor",
      room: RoomID.loft,
      services: [service(1418, nil, [characteristic(C.loftTemperature, .currentTemperature, 24)])]
    )

    return Home(
      id: id,
      name: "Willow House",
      isPrimary: true,
      currentUserName: nil,
      // HomeKit's order of the home's rooms differs from a zone's order.
      rooms: [
        Room(id: RoomID.bedroom, name: "Bedroom", accessoryIDs: [bedroomFan.id, bedsideLamp.id]),
        Room(
          id: RoomID.hall,
          name: "Hall",
          accessoryIDs: [hallMiniSplit.id, hallMiniSplitFan.id, fanOnlyMode.id]
        ),
        Room(
          id: RoomID.kitchen,
          name: "Kitchen",
          accessoryIDs: [kitchenRadiator.id, kitchenLight.id, pantryLight.id]
        ),
        Room(id: RoomID.loft, name: "Loft", accessoryIDs: [loftSensor.id]),
        Room(id: RoomID.lounge, name: "Lounge", accessoryIDs: [loungeHeatPump.id, loungeHeatPumpFanMode.id]),
        Room(id: RoomID.porch, name: "Porch", accessoryIDs: [frontDoorLock.id, sideGateLock.id]),
        Room(id: RoomID.shed, name: "Shed", accessoryIDs: [dripValve.id, hoseValve.id]),
        Room(id: RoomID.study, name: "Study", accessoryIDs: [studyRadiator.id, deskFan.id]),
      ],
      zones: [
        Zone(
          id: ZoneID.downstairs,
          name: "Downstairs",
          roomIDs: [RoomID.lounge, RoomID.kitchen, RoomID.hall]
        ),
        Zone(id: ZoneID.upstairs, name: "Upstairs", roomIDs: [RoomID.bedroom, RoomID.study]),
        Zone(id: ZoneID.garden, name: "Garden", roomIDs: [RoomID.shed]),
        Zone(id: ZoneID.entry, name: "Entry", roomIDs: [RoomID.porch]),
        Zone(id: ZoneID.attic, name: "Attic", roomIDs: [RoomID.loft]),
      ],
      accessories: [
        bedroomFan, bedsideLamp, deskFan, dripValve, fanOnlyMode, frontDoorLock, hallMiniSplit,
        hallMiniSplitFan, hoseValve, kitchenLight, kitchenRadiator, loftSensor, loungeHeatPump,
        loungeHeatPumpFanMode, pantryLight, sideGateLock, studyRadiator,
      ]
    )
  }

  /// A value as HomeKit gives it: a Boolean or a number.
  static func value(_ number: Double) -> CharacteristicValue {
    CharacteristicValue(homeKitValue: NSNumber(value: number))
  }

  static func accessory(_ id: UUID, _ name: String, room: UUID?, services: [Service]) -> Accessory {
    Accessory(
      id: id,
      name: name,
      manufacturer: nil,
      model: nil,
      firmwareVersion: nil,
      category: "",
      isReachable: true,
      isBridged: false,
      isBlocked: false,
      roomID: room,
      services: services
    )
  }

  static func service(_ id: Int, _ kind: ServiceKind?, _ characteristics: [Characteristic]) -> Service {
    Service(
      id: UUID(id),
      name: "",
      serviceType: "",
      isPrimary: true,
      isUserInteractive: true,
      characteristics: characteristics,
      kind: kind
    )
  }

  static func characteristic(_ id: UUID, _ kind: CharacteristicKind, _ number: Double?) -> Characteristic {
    Characteristic(
      id: id,
      localizedDescription: "",
      characteristicType: "",
      metadata: CharacteristicMetadata(
        format: nil,
        units: nil,
        manufacturerDescription: nil,
        minimumValue: nil,
        maximumValue: nil,
        stepValue: nil,
        maxLength: nil
      ),
      properties: CharacteristicProperties(
        isReadable: true,
        isWritable: true,
        supportsEventNotification: true,
        isHidden: false
      ),
      value: number.map(value),
      kind: kind
    )
  }

  /// The zone `id` of Willow House, as the dashboard has it.
  static func zone(_ id: UUID) throws -> DashboardZone {
    try #require(DashboardZones.zones(in: home()).first { $0.id == id })
  }
}
