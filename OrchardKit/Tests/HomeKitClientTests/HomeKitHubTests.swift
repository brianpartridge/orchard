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
    // The hub changes notifications in order, so the light is still on.
    #expect(await notifications.next() == .init(id: thermostat, isOn: true))

    await second.stop()
    #expect(await notifications.next() == .init(id: light, isOn: false))

    await other.stop()
    #expect(await notifications.next() == .init(id: thermostat, isOn: false))
  }

  @Test func aWatchReadsEachValueFirst() async {
    backend.values.withLock {
      $0 = [
        light: CharacteristicValue(homeKitValue: true),
        thermostat: CharacteristicValue(homeKitValue: 21.5),
      ]
    }
    var watch = Watch([light, thermostat], of: hub)

    var read: [UUID: CharacteristicValue] = [:]
    let firstRead = await watch.next()
    read[firstRead?.id ?? UUID()] = firstRead?.value
    let secondRead = await watch.next()
    read[secondRead?.id ?? UUID()] = secondRead?.value
    #expect(
      read == [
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
