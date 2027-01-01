import Foundation
import Testing

@testable import HomeKitClient

@Suite struct HomeKitWriterTests {
  let backend = InMemoryBackend()
  let hub: HomeKitHub
  let writer: HomeKitWriter

  let light = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
  let thermostat = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!

  init() {
    hub = HomeKitHub(backend: backend.backend)
    writer = HomeKitWriter.live(hub: hub)
    backend.writableIDs.withLock { $0 = [light, thermostat] }
  }

  @Test func aWriteReachesTheBackend() async throws {
    var writes = backend.writes.makeAsyncIterator()

    try await writer.write(thermostat, .double(21.5))
    try await writer.write(light, .int(40))

    // The second call is the light's, so the thermostat's write reached it once.
    #expect(await writes.next() == .init(id: thermostat, value: .double(21.5)))
    #expect(await writes.next() == .init(id: light, value: .int(40)))
  }

  @Test func aRefusedWriteThrowsItsCode() async {
    backend.failingWrites.withLock { $0 = [light: 4] }
    var writes = backend.writes.makeAsyncIterator()

    await #expect(throws: HomeKitWriteError.failed(code: 4)) {
      try await writer.write(light, .bool(true))
    }
    #expect(await writes.next() == .init(id: light, value: .bool(true)))
  }

  @Test func anUnknownIDThrows() async {
    let removed = UUID(uuidString: "00000000-0000-0000-0000-00000000000C")!

    await #expect(throws: HomeKitWriteError.unknownCharacteristic) {
      try await writer.write(removed, .bool(true))
    }
  }

  @Test func aWriteReachesTheWatchers() async throws {
    var first = Watch([thermostat], of: hub)
    var second = Watch([thermostat, light], of: hub)

    try await writer.write(thermostat, .double(21.5))

    let update = CharacteristicUpdate(
      id: thermostat,
      value: CharacteristicValue(homeKitValue: NSNumber(value: 21.5))
    )
    #expect(await first.next() == update)
    #expect(await second.next() == update)
  }

  @Test func aWriteReachesOnlyItsWatchers() async throws {
    var lightWatch = Watch([light], of: hub)
    var thermostatWatch = Watch([thermostat], of: hub)

    try await writer.write(thermostat, .double(19))
    try await writer.write(light, .int(40))

    // The thermostat's write came first, so the light's watch skipped it.
    #expect(
      await lightWatch.next()
        == CharacteristicUpdate(id: light, value: CharacteristicValue(homeKitValue: NSNumber(value: 40)))
    )
    #expect(
      await thermostatWatch.next()
        == CharacteristicUpdate(
          id: thermostat,
          value: CharacteristicValue(homeKitValue: NSNumber(value: 19.0))
        )
    )
  }

  @Test func aFailedWriteReachesNoWatcher() async {
    backend.failingWrites.withLock { $0 = [light: 4] }
    var watch = Watch([light], of: hub)

    await #expect(throws: HomeKitWriteError.failed(code: 4)) {
      try await writer.write(light, .bool(true))
    }
    backend.send(.value(CharacteristicUpdate(id: light, value: CharacteristicValue(homeKitValue: false))))

    // The first update is HomeKit's, so the failed write gave none.
    #expect(
      await watch.next() == CharacteristicUpdate(id: light, value: CharacteristicValue(homeKitValue: false))
    )
  }

  @Test func aBooleanReachesWatchersAsOne() async throws {
    var watch = Watch([light], of: hub)

    try await writer.write(light, .bool(true))

    let update = try #require(await watch.next())
    #expect(update.value.number == 1)
    #expect(update.value.text == "1")
  }

  @Test func aWriteStartsTheBackendOnce() async throws {
    try await writer.write(light, .bool(true))
    #expect(backend.starts == 1)

    try await writer.write(thermostat, .double(21.5))
    #expect(backend.starts == 1)
  }
}
