import Foundation
import HomeKitClient

/// One invented home, "Maple House", with fixed ids. The tests of HomeKit
/// Browser use it, never a real home.
///
/// - Rooms: Kitchen, Hall, Study, and Garage with no accessories.
/// - Zones: Downstairs (Kitchen and Hall) and Upstairs (Study).
/// - Accessories: Hall Light and Front Door Lock in the Hall, Study
///   Thermostat in the Study, and Kitchen Sensor, whose service has no name,
///   in the Kitchen. Front Door Lock is bridged and not reachable.
enum InventedHome {
  static let homeID = UUID(0x100)

  static let kitchenID = UUID(0x110)
  static let hallID = UUID(0x111)
  static let studyID = UUID(0x112)
  static let garageID = UUID(0x113)

  static let downstairsID = UUID(0x120)
  static let upstairsID = UUID(0x121)

  static let hallLightID = UUID(0x130)
  static let studyThermostatID = UUID(0x131)
  static let frontDoorLockID = UUID(0x132)
  static let kitchenSensorID = UUID(0x133)

  static let lightbulbID = UUID(0x140)
  static let thermostatID = UUID(0x141)
  static let lockMechanismID = UUID(0x142)
  static let airQualitySensorID = UUID(0x143)

  static let powerStateID = UUID(0x150)
  static let brightnessID = UUID(0x151)
  static let currentTemperatureID = UUID(0x152)
  static let targetTemperatureID = UUID(0x153)
  static let heatingCoolingStateID = UUID(0x154)
  static let lockCurrentStateID = UUID(0x155)
  static let airQualityID = UUID(0x156)

  static let home = Home(
    id: homeID,
    name: "Maple House",
    isPrimary: true,
    currentUserName: "Alex Example",
    rooms: [
      Room(id: kitchenID, name: "Kitchen", accessoryIDs: [kitchenSensorID]),
      Room(id: hallID, name: "Hall", accessoryIDs: [hallLightID, frontDoorLockID]),
      Room(id: studyID, name: "Study", accessoryIDs: [studyThermostatID]),
      Room(id: garageID, name: "Garage", accessoryIDs: []),
    ],
    zones: [
      Zone(id: upstairsID, name: "Upstairs", roomIDs: [studyID]),
      Zone(id: downstairsID, name: "Downstairs", roomIDs: [kitchenID, hallID]),
    ],
    accessories: [hallLight, studyThermostat, frontDoorLock, kitchenSensor]
  )

  static let hallLight = Accessory(
    id: hallLightID,
    name: "Hall Light",
    manufacturer: "Example Lighting",
    model: "EL-1",
    firmwareVersion: "1.2.0",
    category: "Lightbulb",
    isReachable: true,
    isBridged: false,
    isBlocked: false,
    roomID: hallID,
    services: [
      Service(
        id: lightbulbID,
        name: "Hall Light",
        serviceType: "public.hap.service.lightbulb",
        isPrimary: true,
        isUserInteractive: true,
        characteristics: [
          Characteristic(
            id: powerStateID,
            localizedDescription: "Power State",
            characteristicType: "public.hap.characteristic.on",
            metadata: CharacteristicMetadata(
              format: "bool",
              units: nil,
              manufacturerDescription: nil,
              minimumValue: nil,
              maximumValue: nil,
              stepValue: nil,
              maxLength: nil
            ),
            properties: readWriteNotify,
            value: CharacteristicValue(homeKitValue: false)
          ),
          Characteristic(
            id: brightnessID,
            localizedDescription: "Brightness",
            characteristicType: "public.hap.characteristic.brightness",
            metadata: CharacteristicMetadata(
              format: "int",
              units: "percentage",
              manufacturerDescription: nil,
              minimumValue: 0,
              maximumValue: 100,
              stepValue: 1,
              maxLength: nil
            ),
            properties: readWriteNotify,
            value: CharacteristicValue(homeKitValue: 80)
          ),
        ]
      )
    ]
  )

  static let studyThermostat = Accessory(
    id: studyThermostatID,
    name: "Study Thermostat",
    manufacturer: "Example Climate",
    model: "EC-20",
    firmwareVersion: "3.0.1",
    category: "Thermostat",
    isReachable: true,
    isBridged: false,
    isBlocked: false,
    roomID: studyID,
    services: [
      Service(
        id: thermostatID,
        name: "Thermostat",
        serviceType: "public.hap.service.thermostat",
        isPrimary: true,
        isUserInteractive: true,
        characteristics: [
          Characteristic(
            id: currentTemperatureID,
            localizedDescription: "Current Temperature",
            characteristicType: "public.hap.characteristic.temperature.current",
            metadata: CharacteristicMetadata(
              format: "float",
              units: "celsius",
              manufacturerDescription: "Room temperature",
              minimumValue: 0,
              maximumValue: 100,
              stepValue: 0.1,
              maxLength: nil
            ),
            properties: readNotify,
            value: CharacteristicValue(homeKitValue: 21.5)
          ),
          Characteristic(
            id: targetTemperatureID,
            localizedDescription: "Target Temperature",
            characteristicType: "public.hap.characteristic.temperature.target",
            metadata: CharacteristicMetadata(
              format: "float",
              units: "celsius",
              manufacturerDescription: nil,
              minimumValue: 10,
              maximumValue: 38,
              stepValue: 0.5,
              maxLength: nil
            ),
            properties: readWriteNotify,
            value: CharacteristicValue(homeKitValue: 20.0)
          ),
          Characteristic(
            id: heatingCoolingStateID,
            localizedDescription: "Current Heating Cooling State",
            characteristicType: "public.hap.characteristic.heating-cooling.current",
            metadata: CharacteristicMetadata(
              format: "uint8",
              units: nil,
              manufacturerDescription: nil,
              minimumValue: 0,
              maximumValue: 2,
              stepValue: 1,
              maxLength: nil
            ),
            properties: readNotify,
            value: CharacteristicValue(homeKitValue: 1)
          ),
        ]
      )
    ]
  )

  static let frontDoorLock = Accessory(
    id: frontDoorLockID,
    name: "Front Door Lock",
    manufacturer: nil,
    model: nil,
    firmwareVersion: nil,
    category: "Door Lock",
    isReachable: false,
    isBridged: true,
    isBlocked: false,
    roomID: hallID,
    services: [
      Service(
        id: lockMechanismID,
        name: "Front Door Lock",
        serviceType: "public.hap.service.lock-mechanism",
        isPrimary: true,
        isUserInteractive: true,
        characteristics: [
          Characteristic(
            id: lockCurrentStateID,
            localizedDescription: "Lock Current State",
            characteristicType: "public.hap.characteristic.lock-mechanism.current-state",
            metadata: noMetadata,
            properties: readNotify,
            value: nil
          )
        ]
      )
    ]
  )

  static let kitchenSensor = Accessory(
    id: kitchenSensorID,
    name: "Kitchen Sensor",
    manufacturer: "Example Air",
    model: "EA-3",
    firmwareVersion: "0.9",
    category: "Sensor",
    isReachable: true,
    isBridged: false,
    isBlocked: false,
    roomID: kitchenID,
    services: [
      Service(
        id: airQualitySensorID,
        name: "",
        serviceType: "public.hap.service.sensor.air-quality",
        isPrimary: false,
        isUserInteractive: true,
        characteristics: [
          Characteristic(
            id: airQualityID,
            localizedDescription: "Air Quality",
            characteristicType: "public.hap.characteristic.air-quality",
            metadata: noMetadata,
            properties: readNotify,
            value: CharacteristicValue(homeKitValue: 1)
          )
        ]
      )
    ]
  )

  static let noMetadata = CharacteristicMetadata(
    format: nil,
    units: nil,
    manufacturerDescription: nil,
    minimumValue: nil,
    maximumValue: nil,
    stepValue: nil,
    maxLength: nil
  )

  static let readNotify = CharacteristicProperties(
    isReadable: true,
    isWritable: false,
    supportsEventNotification: true,
    isHidden: false
  )

  static let readWriteNotify = CharacteristicProperties(
    isReadable: true,
    isWritable: true,
    supportsEventNotification: true,
    isHidden: false
  )
}

/// The ids of tree items, written out here and not with the applet's code,
/// so that a change of the format fails the tests.
enum ItemID {
  static let home = "home-\(InventedHome.homeID.uuidString)"
  static let hall = "\(home)/room-\(InventedHome.hallID.uuidString)"
  static let hallLight = "\(hall)/accessory-\(InventedHome.hallLightID.uuidString)"
  static let lightbulb = "\(hallLight)/service-\(InventedHome.lightbulbID.uuidString)"
  static let brightness = "\(lightbulb)/characteristic-\(InventedHome.brightnessID.uuidString)"
  static let frontDoorLock = "\(hall)/accessory-\(InventedHome.frontDoorLockID.uuidString)"
  static let lockMechanism = "\(frontDoorLock)/service-\(InventedHome.lockMechanismID.uuidString)"
  static let lockCurrentState =
    "\(lockMechanism)/characteristic-\(InventedHome.lockCurrentStateID.uuidString)"
  static let study = "\(home)/room-\(InventedHome.studyID.uuidString)"
  static let studyThermostat = "\(study)/accessory-\(InventedHome.studyThermostatID.uuidString)"
  static let thermostat = "\(studyThermostat)/service-\(InventedHome.thermostatID.uuidString)"
  static let currentTemperature =
    "\(thermostat)/characteristic-\(InventedHome.currentTemperatureID.uuidString)"
  static let kitchen = "\(home)/room-\(InventedHome.kitchenID.uuidString)"
  static let kitchenSensor = "\(kitchen)/accessory-\(InventedHome.kitchenSensorID.uuidString)"
  static let airQualitySensor = "\(kitchenSensor)/service-\(InventedHome.airQualitySensorID.uuidString)"
  static let downstairs = "\(home)/zone-\(InventedHome.downstairsID.uuidString)"
  static let downstairsHall = "\(downstairs)/room-\(InventedHome.hallID.uuidString)"
  static let downstairsKitchen = "\(downstairs)/room-\(InventedHome.kitchenID.uuidString)"
  static let downstairsKitchenSensor =
    "\(downstairsKitchen)/accessory-\(InventedHome.kitchenSensorID.uuidString)"
  static let upstairs = "\(home)/zone-\(InventedHome.upstairsID.uuidString)"
  static let upstairsStudy = "\(upstairs)/room-\(InventedHome.studyID.uuidString)"
  static let upstairsStudyThermostat =
    "\(upstairsStudy)/accessory-\(InventedHome.studyThermostatID.uuidString)"
  static let upstairsCurrentTemperature =
    "\(upstairsStudyThermostat)/service-\(InventedHome.thermostatID.uuidString)"
    + "/characteristic-\(InventedHome.currentTemperatureID.uuidString)"
  static let downstairsBrightness =
    "\(downstairsHall)/accessory-\(InventedHome.hallLightID.uuidString)"
    + "/service-\(InventedHome.lightbulbID.uuidString)"
    + "/characteristic-\(InventedHome.brightnessID.uuidString)"
}
