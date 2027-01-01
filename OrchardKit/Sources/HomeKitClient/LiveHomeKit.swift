#if canImport(HomeKit)
  import Foundation
  @preconcurrency import HomeKit

  /// The one `HMHomeManager` of the process, and the delegate of it, of each
  /// home and of each accessory. It turns HomeKit's graph into values. On a
  /// characteristic it calls only `readValue()`, `enableNotification(_:)`
  /// and, for ``HomeKitWriter`` alone, `writeValue(_:)`.
  ///
  /// HomeKit calls every delegate method on the main queue, because no code
  /// here gives a home manager another queue. So the `nonisolated` delegate
  /// methods run on the main actor, and `MainActor.assumeIsolated` is safe.
  @MainActor
  final class LiveHomeKit: NSObject {
    /// The error of a read or a notification change of an id that HomeKit
    /// does not list, such as one of a removed accessory.
    struct UnknownCharacteristic: Error {}

    /// Made in ``start(_:)``, never before.
    private var manager: HMHomeManager?
    private var continuation: AsyncStream<HomeKitEvent>.Continuation?
    /// The homes, or `nil` until `homeManagerDidUpdateHomes`.
    private var homes: [Home]?
    /// The characteristics of the newest graph, for reads and notifications.
    private var characteristics: [UUID: HMCharacteristic] = [:]
    /// The last update sent, so that the same one is not sent twice.
    private var lastUpdate: HomesUpdate?

    /// Makes nothing: the home manager waits for ``start(_:)``.
    nonisolated override init() {
      super.init()
    }

    /// Makes the home manager, and sends each event to `continuation`.
    func start(_ continuation: AsyncStream<HomeKitEvent>.Continuation) {
      guard manager == nil else { return }
      self.continuation = continuation
      let manager = HMHomeManager()
      manager.delegate = self
      self.manager = manager
      sendHomes()
    }

    /// Reads one value from the accessory.
    func read(_ id: UUID) async throws -> CharacteristicValue? {
      guard let characteristic = characteristics[id] else { throw UnknownCharacteristic() }
      try await characteristic.readValue()
      return characteristic.value.map(CharacteristicValue.init(homeKitValue:))
    }

    /// Turns HomeKit's notification of changes of one characteristic on or off.
    func setNotifications(_ id: UUID, _ isOn: Bool) async throws {
      guard let characteristic = characteristics[id] else { throw UnknownCharacteristic() }
      try await characteristic.enableNotification(isOn)
    }

    /// Writes one characteristic, as an `NSNumber`, as Swift's bridging gave
    /// it in the old app. Only the code of HomeKit's error is kept: its
    /// `localizedDescription` can name an accessory.
    func write(_ id: UUID, _ value: CharacteristicWrite) async throws(HomeKitWriteError) {
      guard let characteristic = characteristics[id] else { throw .unknownCharacteristic }
      do {
        try await characteristic.writeValue(value.number)
      } catch {
        throw .failed(code: (error as NSError).code)
      }
    }

    /// The first homes, from `homeManagerDidUpdateHomes`. Until then no other
    /// callback reads the graph, so the homes are never sent early.
    fileprivate func loadHomes() {
      homes = homes ?? []
      refreshHomes()
    }

    /// Reads the whole graph again, becomes the delegate of each home and
    /// accessory in it, and sends the homes. Before ``loadHomes()`` it does
    /// nothing.
    fileprivate func refreshHomes() {
      guard let manager, homes != nil else { return }
      var characteristics: [UUID: HMCharacteristic] = [:]
      for home in manager.homes {
        home.delegate = self
        for accessory in home.accessories {
          accessory.delegate = self
          for service in accessory.services {
            for characteristic in service.characteristics {
              characteristics[characteristic.uniqueIdentifier] = characteristic
            }
          }
        }
      }
      self.characteristics = characteristics
      homes = manager.homes.map(Self.home)
      sendHomes()
    }

    /// Sends the homes with the access that HomeKit's status gives, when the
    /// status gives one and it is new.
    fileprivate func sendHomes() {
      guard let status = manager?.authorizationStatus else { return }
      guard
        let update = HomeKitAccessRule.update(
          isDetermined: status.contains(.determined),
          isRestricted: status.contains(.restricted),
          isAuthorized: status.contains(.authorized),
          homes: homes
        ),
        update != lastUpdate
      else { return }
      lastUpdate = update
      continuation?.yield(.homes(update))
    }

    fileprivate func send(_ update: CharacteristicUpdate) {
      continuation?.yield(.value(update))
    }
  }

  // MARK: - The graph as values

  extension LiveHomeKit {
    private static func home(_ home: HMHome) -> Home {
      // The first room that lists each accessory, as the old capture finds
      // it. `accessory.room` can be the room for the entire home.
      var roomIDs: [UUID: UUID] = [:]
      for room in home.rooms {
        for accessory in room.accessories where roomIDs[accessory.uniqueIdentifier] == nil {
          roomIDs[accessory.uniqueIdentifier] = room.uniqueIdentifier
        }
      }
      return Home(
        id: home.uniqueIdentifier,
        name: home.name,
        isPrimary: home.isPrimary,
        currentUserName: home.currentUser.name,
        rooms: home.rooms.map { room in
          Room(
            id: room.uniqueIdentifier,
            name: room.name,
            accessoryIDs: room.accessories.map(\.uniqueIdentifier)
          )
        },
        zones: home.zones.map { zone in
          Zone(id: zone.uniqueIdentifier, name: zone.name, roomIDs: zone.rooms.map(\.uniqueIdentifier))
        },
        accessories: home.accessories.map { accessory in
          Self.accessory(accessory, roomID: roomIDs[accessory.uniqueIdentifier])
        }
      )
    }

    private static func accessory(_ accessory: HMAccessory, roomID: UUID?) -> Accessory {
      Accessory(
        id: accessory.uniqueIdentifier,
        name: accessory.name,
        manufacturer: accessory.manufacturer,
        model: accessory.model,
        firmwareVersion: accessory.firmwareVersion,
        category: accessory.category.localizedDescription,
        isReachable: accessory.isReachable,
        isBridged: accessory.isBridged,
        isBlocked: accessory.isBlocked,
        roomID: roomID,
        services: accessory.services.map(service)
      )
    }

    private static func service(_ service: HMService) -> Service {
      Service(
        id: service.uniqueIdentifier,
        name: service.name,
        serviceType: service.serviceType,
        isPrimary: service.isPrimaryService,
        isUserInteractive: service.isUserInteractive,
        characteristics: service.characteristics.map(characteristic),
        kind: serviceKinds[service.serviceType]
      )
    }

    private static func characteristic(_ characteristic: HMCharacteristic) -> Characteristic {
      let metadata = characteristic.metadata
      let properties = characteristic.properties
      return Characteristic(
        id: characteristic.uniqueIdentifier,
        localizedDescription: characteristic.localizedDescription,
        characteristicType: characteristic.characteristicType,
        metadata: CharacteristicMetadata(
          format: metadata?.format,
          units: metadata?.units,
          manufacturerDescription: metadata?.manufacturerDescription,
          minimumValue: metadata?.minimumValue as? Double,
          maximumValue: metadata?.maximumValue as? Double,
          stepValue: metadata?.stepValue as? Double,
          maxLength: metadata?.maxLength as? Int
        ),
        properties: CharacteristicProperties(
          isReadable: properties.contains(HMCharacteristicPropertyReadable),
          isWritable: properties.contains(HMCharacteristicPropertyWritable),
          supportsEventNotification: properties.contains(HMCharacteristicPropertySupportsEventNotification),
          isHidden: properties.contains(HMCharacteristicPropertyHidden)
        ),
        value: characteristic.value.map(CharacteristicValue.init(homeKitValue:)),
        kind: characteristicKinds[characteristic.characteristicType]
      )
    }

    /// The kind of each service type that Comfort Zone uses. Every other type
    /// has none.
    private static let serviceKinds: [String: ServiceKind] = [
      HMServiceTypeThermostat: .thermostat,
      HMServiceTypeFan: .fan,
      HMServiceTypeVentilationFan: .ventilationFan,
      HMServiceTypeSwitch: .switch,
      HMServiceTypeLightbulb: .lightbulb,
      HMServiceTypeValve: .valve,
      HMServiceTypeLockMechanism: .lockMechanism,
    ]

    /// The kind of each characteristic type that Comfort Zone uses. Every
    /// other type has none.
    private static let characteristicKinds: [String: CharacteristicKind] = [
      HMCharacteristicTypePowerState: .powerState,
      HMCharacteristicTypeActive: .active,
      HMCharacteristicTypeBrightness: .brightness,
      HMCharacteristicTypeCurrentTemperature: .currentTemperature,
      HMCharacteristicTypeTargetTemperature: .targetTemperature,
      HMCharacteristicTypeCurrentHeatingCooling: .currentHeatingCooling,
      HMCharacteristicTypeTargetHeatingCooling: .targetHeatingCooling,
      HMCharacteristicTypeRotationSpeed: .rotationSpeed,
      HMCharacteristicTypeSwingMode: .swingMode,
      HMCharacteristicTypeTargetFanState: .targetFanState,
      HMCharacteristicTypeCurrentFanState: .currentFanState,
      HMCharacteristicTypeCurrentLockMechanismState: .currentLockMechanismState,
    ]
  }

  // MARK: - Delegates
  //
  // The callbacks of the old app's `HomeKitStore.swift`. Each one that changes
  // the structure, a name or reachability reads the whole graph again.

  extension LiveHomeKit: HMHomeManagerDelegate {
    nonisolated func homeManager(_ manager: HMHomeManager, didUpdate status: HMHomeManagerAuthorizationStatus)
    {
      // Once the homes have come, read them again: HomeKit may have given
      // them before the user allowed access, with none in them.
      MainActor.assumeIsolated {
        if self.homes == nil {
          self.sendHomes()
        } else {
          self.refreshHomes()
        }
      }
    }

    nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
      MainActor.assumeIsolated { self.loadHomes() }
    }

    nonisolated func homeManagerDidUpdatePrimaryHome(_ manager: HMHomeManager) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }

    nonisolated func homeManager(_ manager: HMHomeManager, didAdd home: HMHome) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }

    nonisolated func homeManager(_ manager: HMHomeManager, didRemove home: HMHome) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }
  }

  extension LiveHomeKit: HMHomeDelegate {
    nonisolated func homeDidUpdateName(_ home: HMHome) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }

    nonisolated func home(_ home: HMHome, didAdd accessory: HMAccessory) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }

    nonisolated func home(_ home: HMHome, didRemove accessory: HMAccessory) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }

    nonisolated func home(_ home: HMHome, didUpdate room: HMRoom, for accessory: HMAccessory) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }

    nonisolated func home(_ home: HMHome, didUnblockAccessory accessory: HMAccessory) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }

    nonisolated func home(_ home: HMHome, didAdd room: HMRoom) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }

    nonisolated func home(_ home: HMHome, didRemove room: HMRoom) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }

    nonisolated func home(_ home: HMHome, didUpdateNameFor room: HMRoom) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }

    nonisolated func home(_ home: HMHome, didAdd zone: HMZone) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }

    nonisolated func home(_ home: HMHome, didRemove zone: HMZone) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }

    nonisolated func home(_ home: HMHome, didUpdateNameFor zone: HMZone) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }

    // The old app named these two `didAddRoom` and `didRemoveRoom`, which
    // HomeKit never called.
    nonisolated func home(_ home: HMHome, didAdd room: HMRoom, to zone: HMZone) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }

    nonisolated func home(_ home: HMHome, didRemove room: HMRoom, from zone: HMZone) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }
  }

  extension LiveHomeKit: HMAccessoryDelegate {
    nonisolated func accessory(
      _ accessory: HMAccessory,
      service: HMService,
      didUpdateValueFor characteristic: HMCharacteristic
    ) {
      MainActor.assumeIsolated {
        guard let value = characteristic.value else { return }
        self.send(
          CharacteristicUpdate(
            id: characteristic.uniqueIdentifier,
            value: CharacteristicValue(homeKitValue: value)
          )
        )
      }
    }

    nonisolated func accessoryDidUpdateReachability(_ accessory: HMAccessory) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }

    nonisolated func accessoryDidUpdateName(_ accessory: HMAccessory) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }

    nonisolated func accessoryDidUpdateServices(_ accessory: HMAccessory) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }

    nonisolated func accessory(_ accessory: HMAccessory, didUpdateNameFor service: HMService) {
      MainActor.assumeIsolated { self.refreshHomes() }
    }
  }
#endif
