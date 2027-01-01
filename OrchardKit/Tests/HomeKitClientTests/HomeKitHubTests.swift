import Foundation
import Testing

@testable import HomeKitClient

@Suite struct HomeKitHubTests {
  let backend = InMemoryBackend()
  let hub: HomeKitHub

  let light = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
  let thermostat = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!

  init() {
    hub = HomeKitHub(backend: backend.backend)
  }

  let maple = Home(
    id: UUID(uuidString: "00000000-0000-0000-0000-000000000101")!,
    name: "Maple House",
    isPrimary: true,
    currentUserName: "Sam",
    rooms: [],
    zones: [],
    accessories: []
  )
  let cabin = Home(
    id: UUID(uuidString: "00000000-0000-0000-0000-000000000102")!,
    name: "Cabin",
    isPrimary: false,
    currentUserName: nil,
    rooms: [],
    zones: [],
    accessories: []
  )

  /// A home with one accessory and one service, with the kinds given.
  func home(serviceKind: ServiceKind?, characteristicKind: CharacteristicKind?) -> Home {
    Home(
      id: UUID(uuidString: "00000000-0000-0000-0000-000000000103")!,
      name: "Willow House",
      isPrimary: true,
      currentUserName: nil,
      rooms: [],
      zones: [],
      accessories: [
        Accessory(
          id: UUID(uuidString: "00000000-0000-0000-0000-000000000201")!,
          name: "Study Radiator",
          manufacturer: nil,
          model: nil,
          firmwareVersion: nil,
          category: "Thermostat",
          isReachable: true,
          isBridged: false,
          isBlocked: false,
          roomID: nil,
          services: [
            Service(
              id: UUID(uuidString: "00000000-0000-0000-0000-000000000301")!,
              name: "Study Radiator",
              serviceType: "service",
              isPrimary: true,
              isUserInteractive: true,
              characteristics: [
                Characteristic(
                  id: thermostat,
                  localizedDescription: "Target Temperature",
                  characteristicType: "characteristic",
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
                  value: nil,
                  kind: characteristicKind
                )
              ],
              kind: serviceKind
            )
          ]
        )
      ]
    )
  }

  @Test func anUpdateKeepsTheKinds() async throws {
    var homes = hub.homes().makeAsyncIterator()

    backend.send(
      .homes(
        HomesUpdate(
          access: .authorized,
          homes: [home(serviceKind: .thermostat, characteristicKind: .targetTemperature)]
        )
      )
    )

    let update = try #require(await homes.next())
    let service = try #require(update.homes.first?.accessories.first?.services.first)
    #expect(service.kind == .thermostat)
    #expect(service.characteristics.first?.kind == .targetTemperature)
  }

  @Test func aServiceWithNoKindStaysNil() async throws {
    var homes = hub.homes().makeAsyncIterator()
    let sensor = Service(
      id: UUID(uuidString: "00000000-0000-0000-0000-000000000302")!,
      name: "Sensor",
      serviceType: "service",
      isPrimary: false,
      isUserInteractive: true,
      characteristics: []
    )
    var willow = home(serviceKind: nil, characteristicKind: nil)
    willow.accessories[0].services.append(sensor)

    backend.send(.homes(HomesUpdate(access: .authorized, homes: [willow])))

    let update = try #require(await homes.next())
    let services = try #require(update.homes.first?.accessories.first?.services)
    #expect(services.map(\.kind) == [nil, nil])
    #expect(services.first?.characteristics.first?.kind == nil)
  }

  @Test func makingTheHubStartsNothing() {
    _ = HomeKitClient.live(hub: hub)

    #expect(backend.starts == 0)
  }

  @Test func theFirstCallStartsTheBackendOnce() {
    _ = hub.homes()
    #expect(backend.starts == 1)

    _ = hub.homes()
    _ = hub.watch([light])
    #expect(backend.starts == 1)
  }

  @Test func theFirstWatchStartsTheBackend() {
    _ = hub.watch([light])

    #expect(backend.starts == 1)
  }

  @Test func twoFirstCallsStartItOnce() async {
    await withDiscardingTaskGroup { group in
      group.addTask { _ = hub.homes() }
      group.addTask { _ = hub.watch([light]) }
    }

    #expect(backend.starts == 1)
  }

  @Test func readValueStartsTheBackendAndReads() async throws {
    backend.values.withLock { $0 = [light: CharacteristicValue(homeKitValue: true)] }
    var reads = backend.reads.makeAsyncIterator()

    #expect(try await hub.readValue(light) == CharacteristicValue(homeKitValue: true))
    #expect(await reads.next() == light)
    #expect(backend.starts == 1)
  }

  @Test func aSecondCallerGetsTheNewestHomes() async {
    var first = hub.homes().makeAsyncIterator()
    backend.send(.homes(HomesUpdate(access: .authorized, homes: [maple])))
    #expect(await first.next() == HomesUpdate(access: .authorized, homes: [maple]))
    backend.send(.homes(HomesUpdate(access: .authorized, homes: [maple, cabin])))
    #expect(await first.next() == HomesUpdate(access: .authorized, homes: [maple, cabin]))

    var second = hub.homes().makeAsyncIterator()
    #expect(await second.next() == HomesUpdate(access: .authorized, homes: [maple, cabin]))

    backend.send(.homes(HomesUpdate(access: .authorized, homes: [cabin])))
    #expect(await second.next() == HomesUpdate(access: .authorized, homes: [cabin]))
  }

  @Test func eachChangeReachesEveryCaller() async {
    var first = hub.homes().makeAsyncIterator()
    var second = hub.homes().makeAsyncIterator()

    backend.send(.homes(HomesUpdate(access: .authorized, homes: [maple])))
    #expect(await first.next() == HomesUpdate(access: .authorized, homes: [maple]))
    #expect(await second.next() == HomesUpdate(access: .authorized, homes: [maple]))

    backend.send(.homes(HomesUpdate(access: .denied, homes: [])))
    #expect(await first.next() == HomesUpdate(access: .denied, homes: []))
    #expect(await second.next() == HomesUpdate(access: .denied, homes: []))
  }

  @Test func twoWatchersShareOneNotification() async {
    var notifications = backend.notifications.makeAsyncIterator()
    let first = Watch([light], of: hub)
    let second = Watch([light], of: hub)

    #expect(await notifications.next() == .init(id: light, isOn: true))

    await first.stop()
    await second.stop()
    // The next call turns it off, so no second call turned it on.
    #expect(await notifications.next() == .init(id: light, isOn: false))
  }

  @Test func theLastWatcherTurnsTheNotificationOff() async {
    var notifications = backend.notifications.makeAsyncIterator()
    let first = Watch([light], of: hub)
    let second = Watch([light], of: hub)
    #expect(await notifications.next() == .init(id: light, isOn: true))

    await first.stop()
    let other = Watch([thermostat], of: hub)
    // The light still has a watcher, so the next call is the thermostat's.
    #expect(await notifications.next() == .init(id: thermostat, isOn: true))

    await second.stop()
    #expect(await notifications.next() == .init(id: light, isOn: false))

    await other.stop()
    #expect(await notifications.next() == .init(id: thermostat, isOn: false))
  }

  @Test func aSlowNotificationChangeDelaysNoOtherWatch() async {
    backend.holdNotifications(of: light)
    backend.values.withLock { $0 = [thermostat: CharacteristicValue(homeKitValue: 21.5)] }
    var notifications = backend.notifications.makeAsyncIterator()
    let lightWatch = Watch([light], of: hub)
    #expect(await notifications.next() == .init(id: light, isOn: true))

    var thermostatWatch = Watch([thermostat], of: hub)

    #expect(await notifications.next() == .init(id: thermostat, isOn: true))
    #expect(
      await thermostatWatch.next()
        == CharacteristicUpdate(id: thermostat, value: CharacteristicValue(homeKitValue: 21.5))
    )

    backend.releaseNotifications(of: light)
    await lightWatch.stop()
    #expect(await notifications.next() == .init(id: light, isOn: false))
  }

  @Test func aStopDuringTheChangeTurnsItOffAfter() async {
    backend.holdNotifications(of: light)
    var notifications = backend.notifications.makeAsyncIterator()
    let watch = Watch([light], of: hub)
    #expect(await notifications.next() == .init(id: light, isOn: true))

    await watch.stop()
    backend.releaseNotifications(of: light)

    #expect(await notifications.next() == .init(id: light, isOn: false))
  }

  @Test func aNewWatcherDuringTheChangeKeepsItOn() async {
    backend.holdNotifications(of: light)
    var notifications = backend.notifications.makeAsyncIterator()
    let first = Watch([light], of: hub)
    #expect(await notifications.next() == .init(id: light, isOn: true))

    await first.stop()
    let second = Watch([light], of: hub)
    backend.releaseNotifications(of: light)

    // No call turned the light off and on again, so the next is the thermostat's.
    let other = Watch([thermostat], of: hub)
    #expect(await notifications.next() == .init(id: thermostat, isOn: true))

    await second.stop()
    #expect(await notifications.next() == .init(id: light, isOn: false))
    await other.stop()
  }

  @Test func aWatchReadsAfterTheNotificationIsOn() async {
    backend.holdNotifications(of: light)
    backend.values.withLock { $0 = [light: CharacteristicValue(homeKitValue: true)] }
    var notifications = backend.notifications.makeAsyncIterator()
    var reads = backend.reads.makeAsyncIterator()
    var lightWatch = Watch([light], of: hub)
    #expect(await notifications.next() == .init(id: light, isOn: true))

    // The thermostat's read comes first, because the light's waits.
    let thermostatWatch = Watch([thermostat], of: hub)
    #expect(await reads.next() == thermostat)

    backend.releaseNotifications(of: light)
    #expect(await reads.next() == light)
    #expect(
      await lightWatch.next()
        == CharacteristicUpdate(id: light, value: CharacteristicValue(homeKitValue: true))
    )
    await thermostatWatch.stop()
  }

  @Test func aWatchDuringTheOffChangeReadsAfterItIsOnAgain() async {
    backend.holdNotifications(of: light)
    var notifications = backend.notifications.makeAsyncIterator()
    var reads = backend.reads.makeAsyncIterator()
    let first = Watch([light], of: hub)
    #expect(await notifications.next() == .init(id: light, isOn: true))
    backend.passNotification(of: light)
    #expect(await reads.next() == light)

    await first.stop()
    #expect(await notifications.next() == .init(id: light, isOn: false))
    let second = Watch([light], of: hub)
    backend.passNotification(of: light)
    #expect(await notifications.next() == .init(id: light, isOn: true))

    // The light's read waits for its notification, so the thermostat's comes first.
    let other = Watch([thermostat], of: hub)
    #expect(await reads.next() == thermostat)

    backend.releaseNotifications(of: light)
    #expect(await reads.next() == light)
    await second.stop()
    await other.stop()
  }

  @Test func aSecondWatcherReadsAtOnce() async {
    backend.values.withLock { $0 = [light: CharacteristicValue(homeKitValue: true)] }
    var reads = backend.reads.makeAsyncIterator()
    var first = Watch([light], of: hub)
    #expect(await reads.next() == light)
    #expect(
      await first.next() == CharacteristicUpdate(id: light, value: CharacteristicValue(homeKitValue: true))
    )

    var second = Watch([light], of: hub)

    #expect(await reads.next() == light)
    #expect(
      await second.next() == CharacteristicUpdate(id: light, value: CharacteristicValue(homeKitValue: true))
    )
  }

  @Test func aWatchReadsEachValueFirst() async {
    backend.values.withLock {
      $0 = [
        light: CharacteristicValue(homeKitValue: true),
        thermostat: CharacteristicValue(homeKitValue: 21.5),
      ]
    }
    var watch = Watch([light, thermostat], of: hub)

    // The reads run at the same time, so they can end in either order.
    let reads = [await watch.next(), await watch.next()].compactMap { $0 }
    #expect(
      Dictionary(uniqueKeysWithValues: reads.map { ($0.id, $0.value) }) == [
        light: CharacteristicValue(homeKitValue: true),
        thermostat: CharacteristicValue(homeKitValue: 21.5),
      ]
    )

    backend.send(.value(CharacteristicUpdate(id: light, value: CharacteristicValue(homeKitValue: false))))
    #expect(
      await watch.next() == CharacteristicUpdate(id: light, value: CharacteristicValue(homeKitValue: false))
    )
  }

  @Test func aValueChangeReachesOnlyItsWatchers() async {
    var lightWatch = Watch([light], of: hub)
    var thermostatWatch = Watch([thermostat], of: hub)

    backend.send(.value(CharacteristicUpdate(id: thermostat, value: CharacteristicValue(homeKitValue: 19))))
    backend.send(.value(CharacteristicUpdate(id: light, value: CharacteristicValue(homeKitValue: true))))

    // The thermostat's change came first, so the light's watch skipped it.
    #expect(
      await lightWatch.next()
        == CharacteristicUpdate(id: light, value: CharacteristicValue(homeKitValue: true))
    )
    #expect(
      await thermostatWatch.next()
        == CharacteristicUpdate(id: thermostat, value: CharacteristicValue(homeKitValue: 19))
    )
  }

  @Test func aFailedNotificationChangeKeepsTheWatch() async {
    backend.failingNotifications.withLock { $0 = [light] }
    backend.values.withLock { $0 = [light: CharacteristicValue(homeKitValue: true)] }
    var notifications = backend.notifications.makeAsyncIterator()
    var watch = Watch([light], of: hub)

    #expect(await notifications.next() == .init(id: light, isOn: true))
    #expect(
      await watch.next() == CharacteristicUpdate(id: light, value: CharacteristicValue(homeKitValue: true))
    )

    backend.send(.value(CharacteristicUpdate(id: light, value: CharacteristicValue(homeKitValue: false))))
    #expect(
      await watch.next() == CharacteristicUpdate(id: light, value: CharacteristicValue(homeKitValue: false))
    )
  }

  @Test func aFailedReadKeepsTheWatch() async {
    backend.failingReads.withLock { $0 = [light] }
    var reads = backend.reads.makeAsyncIterator()
    var watch = Watch([light], of: hub)

    #expect(await reads.next() == light)

    backend.send(.value(CharacteristicUpdate(id: light, value: CharacteristicValue(homeKitValue: true))))
    #expect(
      await watch.next() == CharacteristicUpdate(id: light, value: CharacteristicValue(homeKitValue: true))
    )
  }
}
