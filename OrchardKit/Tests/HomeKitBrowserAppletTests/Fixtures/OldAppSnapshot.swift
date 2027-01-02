import Foundation
import HomeKitClient

/// A snapshot in the old app's format, written by hand, of the invented home
/// with one more accessory, Spare Plug, which is in no room. Never a real
/// snapshot.
///
/// It has every field: Front Door Lock has no manufacturer, model or
/// firmware, Lock Current State has no value and no metadata, and Spare
/// Plug's Name has a maximum length and is hidden.
enum OldAppSnapshot {
  static let capturedAt = movedAt
  static let appVersion = "1.0 (7)"

  static let sparePlugID = UUID(0x134)
  static let outletID = UUID(0x144)
  static let nameID = UUID(0x157)

  /// The home that the snapshot holds, with HomeKit's values.
  static let home = Home(
    id: InventedHome.homeID,
    name: InventedHome.home.name,
    isPrimary: InventedHome.home.isPrimary,
    currentUserName: InventedHome.home.currentUserName,
    rooms: InventedHome.home.rooms,
    zones: InventedHome.home.zones,
    accessories: InventedHome.home.accessories + [sparePlug]
  )

  static let sparePlug = Accessory(
    id: sparePlugID,
    name: "Spare Plug",
    manufacturer: "Example Power",
    model: "EP-5",
    firmwareVersion: "2.1",
    category: "Outlet",
    isReachable: true,
    isBridged: false,
    isBlocked: false,
    roomID: nil,
    services: [
      Service(
        id: outletID,
        name: "Spare Plug",
        serviceType: "public.hap.service.outlet",
        isPrimary: true,
        isUserInteractive: true,
        characteristics: [
          Characteristic(
            id: nameID,
            localizedDescription: "Name",
            characteristicType: "public.hap.characteristic.name",
            metadata: CharacteristicMetadata(
              format: "string",
              units: nil,
              manufacturerDescription: nil,
              minimumValue: nil,
              maximumValue: nil,
              stepValue: nil,
              maxLength: 64
            ),
            properties: CharacteristicProperties(
              isReadable: true,
              isWritable: false,
              supportsEventNotification: false,
              isHidden: true
            ),
            value: CharacteristicValue(homeKitValue: "Spare Plug")
          )
        ]
      )
    ]
  )

  /// The file, as the old app writes it: sorted keys, ISO 8601 dates, rooms,
  /// zones and accessories in name order, and each value as text.
  static let json = """
    {
      "appVersion" : "1.0 (7)",
      "capturedAt" : "2026-12-12T08:10:00Z",
      "deviceLocalUUIDsNotice" : "HomeKit uniqueIdentifier values are device-local — do not use for cross-device joins.",
      "home" : {
        "accessories" : [
          {
            "category" : "Door Lock",
            "isBlocked" : false,
            "isBridged" : true,
            "isReachable" : false,
            "name" : "Front Door Lock",
            "roomName" : "Hall",
            "services" : [
              {
                "characteristics" : [
                  {
                    "characteristicType" : "public.hap.characteristic.lock-mechanism.current-state",
                    "localizedDescription" : "Lock Current State",
                    "properties" : [
                      "readable",
                      "notify"
                    ],
                    "uniqueIdentifier" : "00000000-0000-0000-0000-000000000155"
                  }
                ],
                "friendlyType" : "lock-mechanism",
                "isPrimary" : true,
                "isUserInteractive" : true,
                "name" : "Front Door Lock",
                "serviceType" : "public.hap.service.lock-mechanism",
                "uniqueIdentifier" : "00000000-0000-0000-0000-000000000142"
              }
            ],
            "uniqueIdentifier" : "00000000-0000-0000-0000-000000000132"
          },
          {
            "category" : "Lightbulb",
            "firmwareVersion" : "1.2.0",
            "isBlocked" : false,
            "isBridged" : false,
            "isReachable" : true,
            "manufacturer" : "Example Lighting",
            "model" : "EL-1",
            "name" : "Hall Light",
            "roomName" : "Hall",
            "services" : [
              {
                "characteristics" : [
                  {
                    "characteristicType" : "public.hap.characteristic.on",
                    "format" : "bool",
                    "localizedDescription" : "Power State",
                    "properties" : [
                      "readable",
                      "writable",
                      "notify"
                    ],
                    "uniqueIdentifier" : "00000000-0000-0000-0000-000000000150",
                    "value" : "false"
                  },
                  {
                    "characteristicType" : "public.hap.characteristic.brightness",
                    "format" : "int",
                    "localizedDescription" : "Brightness",
                    "maximumValue" : 100,
                    "minimumValue" : 0,
                    "properties" : [
                      "readable",
                      "writable",
                      "notify"
                    ],
                    "stepValue" : 1,
                    "uniqueIdentifier" : "00000000-0000-0000-0000-000000000151",
                    "units" : "percentage",
                    "value" : "80"
                  }
                ],
                "friendlyType" : "lightbulb",
                "isPrimary" : true,
                "isUserInteractive" : true,
                "name" : "Hall Light",
                "serviceType" : "public.hap.service.lightbulb",
                "uniqueIdentifier" : "00000000-0000-0000-0000-000000000140"
              }
            ],
            "uniqueIdentifier" : "00000000-0000-0000-0000-000000000130"
          },
          {
            "category" : "Sensor",
            "firmwareVersion" : "0.9",
            "isBlocked" : false,
            "isBridged" : false,
            "isReachable" : true,
            "manufacturer" : "Example Air",
            "model" : "EA-3",
            "name" : "Kitchen Sensor",
            "roomName" : "Kitchen",
            "services" : [
              {
                "characteristics" : [
                  {
                    "characteristicType" : "public.hap.characteristic.air-quality",
                    "localizedDescription" : "Air Quality",
                    "properties" : [
                      "readable",
                      "notify"
                    ],
                    "uniqueIdentifier" : "00000000-0000-0000-0000-000000000156",
                    "value" : "1"
                  }
                ],
                "friendlyType" : "air-quality",
                "isPrimary" : false,
                "isUserInteractive" : true,
                "name" : "",
                "serviceType" : "public.hap.service.sensor.air-quality",
                "uniqueIdentifier" : "00000000-0000-0000-0000-000000000143"
              }
            ],
            "uniqueIdentifier" : "00000000-0000-0000-0000-000000000133"
          },
          {
            "category" : "Outlet",
            "firmwareVersion" : "2.1",
            "isBlocked" : false,
            "isBridged" : false,
            "isReachable" : true,
            "manufacturer" : "Example Power",
            "model" : "EP-5",
            "name" : "Spare Plug",
            "services" : [
              {
                "characteristics" : [
                  {
                    "characteristicType" : "public.hap.characteristic.name",
                    "format" : "string",
                    "localizedDescription" : "Name",
                    "maxLength" : 64,
                    "properties" : [
                      "readable",
                      "hidden"
                    ],
                    "uniqueIdentifier" : "00000000-0000-0000-0000-000000000157",
                    "value" : "Spare Plug"
                  }
                ],
                "friendlyType" : "outlet",
                "isPrimary" : true,
                "isUserInteractive" : true,
                "name" : "Spare Plug",
                "serviceType" : "public.hap.service.outlet",
                "uniqueIdentifier" : "00000000-0000-0000-0000-000000000144"
              }
            ],
            "uniqueIdentifier" : "00000000-0000-0000-0000-000000000134"
          },
          {
            "category" : "Thermostat",
            "firmwareVersion" : "3.0.1",
            "isBlocked" : false,
            "isBridged" : false,
            "isReachable" : true,
            "manufacturer" : "Example Climate",
            "model" : "EC-20",
            "name" : "Study Thermostat",
            "roomName" : "Study",
            "services" : [
              {
                "characteristics" : [
                  {
                    "characteristicType" : "public.hap.characteristic.temperature.current",
                    "format" : "float",
                    "localizedDescription" : "Current Temperature",
                    "manufacturerDescription" : "Room temperature",
                    "maximumValue" : 100,
                    "minimumValue" : 0,
                    "properties" : [
                      "readable",
                      "notify"
                    ],
                    "stepValue" : 0.1,
                    "uniqueIdentifier" : "00000000-0000-0000-0000-000000000152",
                    "units" : "celsius",
                    "value" : "21.5"
                  },
                  {
                    "characteristicType" : "public.hap.characteristic.temperature.target",
                    "format" : "float",
                    "localizedDescription" : "Target Temperature",
                    "maximumValue" : 38,
                    "minimumValue" : 10,
                    "properties" : [
                      "readable",
                      "writable",
                      "notify"
                    ],
                    "stepValue" : 0.5,
                    "uniqueIdentifier" : "00000000-0000-0000-0000-000000000153",
                    "units" : "celsius",
                    "value" : "20.0"
                  },
                  {
                    "characteristicType" : "public.hap.characteristic.heating-cooling.current",
                    "format" : "uint8",
                    "localizedDescription" : "Current Heating Cooling State",
                    "maximumValue" : 2,
                    "minimumValue" : 0,
                    "properties" : [
                      "readable",
                      "notify"
                    ],
                    "stepValue" : 1,
                    "uniqueIdentifier" : "00000000-0000-0000-0000-000000000154",
                    "value" : "1"
                  }
                ],
                "friendlyType" : "thermostat",
                "isPrimary" : true,
                "isUserInteractive" : true,
                "name" : "Thermostat",
                "serviceType" : "public.hap.service.thermostat",
                "uniqueIdentifier" : "00000000-0000-0000-0000-000000000141"
              }
            ],
            "uniqueIdentifier" : "00000000-0000-0000-0000-000000000131"
          }
        ],
        "currentUserName" : "Alex Example",
        "isPrimary" : true,
        "name" : "Maple House",
        "rooms" : [
          {
            "accessoryIdentifiers" : [

            ],
            "name" : "Garage",
            "uniqueIdentifier" : "00000000-0000-0000-0000-000000000113"
          },
          {
            "accessoryIdentifiers" : [
              "00000000-0000-0000-0000-000000000130",
              "00000000-0000-0000-0000-000000000132"
            ],
            "name" : "Hall",
            "uniqueIdentifier" : "00000000-0000-0000-0000-000000000111"
          },
          {
            "accessoryIdentifiers" : [
              "00000000-0000-0000-0000-000000000133"
            ],
            "name" : "Kitchen",
            "uniqueIdentifier" : "00000000-0000-0000-0000-000000000110"
          },
          {
            "accessoryIdentifiers" : [
              "00000000-0000-0000-0000-000000000131"
            ],
            "name" : "Study",
            "uniqueIdentifier" : "00000000-0000-0000-0000-000000000112"
          }
        ],
        "uniqueIdentifier" : "00000000-0000-0000-0000-000000000100",
        "zones" : [
          {
            "name" : "Downstairs",
            "roomNames" : [
              "Hall",
              "Kitchen"
            ],
            "uniqueIdentifier" : "00000000-0000-0000-0000-000000000120"
          },
          {
            "name" : "Upstairs",
            "roomNames" : [
              "Study"
            ],
            "uniqueIdentifier" : "00000000-0000-0000-0000-000000000121"
          }
        ]
      }
    }
    """
}
