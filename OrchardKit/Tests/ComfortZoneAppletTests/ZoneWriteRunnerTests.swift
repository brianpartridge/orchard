import Dependencies
import Foundation
import HomeKitClient
import Testing

@testable import ComfortZoneApplet

/// The runner of an apply. The rules are *Applying* in
/// `docs/plans/0003-comfort-zone.md`.
@Suite struct ZoneWriteRunnerTests {
  let fake = FakeWrites()

  /// A runner that writes through ``fake``.
  func makeRunner() -> ZoneWriteRunner {
    withDependencies {
      $0.homeKitWriter.write = fake.write
    } operation: {
      ZoneWriteRunner()
    }
  }

  /// A write to the characteristic `id` of the accessory `accessory`, named `name`.
  func write(_ id: Int, accessory: Int, _ name: String) -> PlannedWrite {
    PlannedWrite(
      characteristicID: UUID(id),
      value: .bool(true),
      accessoryID: UUID(accessory),
      accessoryDisplayName: name
    )
  }

  @Test
  func writesInOneRoomRunInOrder() async throws {
    let runner = makeRunner()
    let room = RoomWrites(
      roomID: UUID(1),
      writes: [
        write(11, accessory: 21, "Hall - Heat Pump"),
        write(12, accessory: 21, "Hall - Heat Pump"),
        write(13, accessory: 22, "Hall - Fan"),
      ]
    )
    var writes = fake.writes.makeAsyncIterator()

    async let result = runner.run([room])

    let first = try #require(await writes.next())
    #expect(first.id == UUID(11))
    // The next write starts only when this one ends.
    #expect(fake.startedIDs.value == [UUID(11)])
    first.succeed()
    let second = try #require(await writes.next())
    #expect(second.id == UUID(12))
    #expect(fake.startedIDs.value == [UUID(11), UUID(12)])
    second.succeed()
    let third = try #require(await writes.next())
    #expect(third.id == UUID(13))
    third.succeed()
    #expect(await result == ApplyResult(failed: []))
  }

  @Test
  func roomsRunAtTheSameTime() async throws {
    let runner = makeRunner()
    let hall = RoomWrites(
      roomID: UUID(1),
      writes: [write(11, accessory: 21, "Hall - Heat Pump"), write(12, accessory: 21, "Hall - Heat Pump")]
    )
    let study = RoomWrites(
      roomID: UUID(2),
      writes: [write(13, accessory: 22, "Study - Radiator"), write(14, accessory: 22, "Study - Radiator")]
    )
    var writes = fake.writes.makeAsyncIterator()

    async let result = runner.run([hall, study])

    // The first write of each room starts while the other's is held.
    let first = try #require(await writes.next())
    let second = try #require(await writes.next())
    #expect(Set([first.id, second.id]) == [UUID(11), UUID(13)])
    first.succeed()
    second.succeed()
    let third = try #require(await writes.next())
    let fourth = try #require(await writes.next())
    #expect(Set([third.id, fourth.id]) == [UUID(12), UUID(14)])
    third.succeed()
    fourth.succeed()
    #expect(await result == ApplyResult(failed: []))
  }

  @Test
  func aFailedWriteDoesNotStopTheRoom() async throws {
    let runner = makeRunner()
    let room = RoomWrites(
      roomID: UUID(1),
      writes: [
        write(11, accessory: 21, "Kitchen - Pantry Light"), write(12, accessory: 22, "Kitchen - Light"),
      ]
    )
    var writes = fake.writes.makeAsyncIterator()

    async let result = runner.run([room])

    try #require(await writes.next()).fail()
    let second = try #require(await writes.next())
    #expect(second.id == UUID(12))
    second.succeed()
    #expect(await result == ApplyResult(failed: ["Kitchen - Pantry Light"]))
  }

  @Test
  func failuresNameEachAccessoryOnce() async throws {
    let runner = makeRunner()
    let loft = RoomWrites(
      roomID: UUID(1),
      writes: [write(11, accessory: 21, "Loft - Lamp 10"), write(12, accessory: 21, "Loft - Lamp 10")]
    )
    let porch = RoomWrites(roomID: UUID(2), writes: [write(13, accessory: 22, "Porch - Lamp 2")])
    var writes = fake.writes.makeAsyncIterator()

    async let result = runner.run([loft, porch])

    try #require(await writes.next()).fail()
    try #require(await writes.next()).fail()
    try #require(await writes.next()).fail()
    #expect(await result == ApplyResult(failed: ["Loft - Lamp 10", "Porch - Lamp 2"]))
  }

  @Test
  func failuresAreInNameOrder() async throws {
    let runner = makeRunner()
    let room = RoomWrites(
      roomID: UUID(1),
      writes: [write(11, accessory: 21, "Hall - Lamp 10"), write(12, accessory: 22, "Hall - Lamp 2")]
    )
    var writes = fake.writes.makeAsyncIterator()

    async let result = runner.run([room])

    try #require(await writes.next()).fail()
    try #require(await writes.next()).fail()
    // In `localizedStandardCompare` order, so 2 comes before 10.
    #expect(await result == ApplyResult(failed: ["Hall - Lamp 2", "Hall - Lamp 10"]))
  }

  @Test
  func noFailureNamesNothing() async {
    let runner = withDependencies {
      $0.homeKitWriter.write = { _, _ in }
    } operation: {
      ZoneWriteRunner()
    }
    let rooms = [
      RoomWrites(roomID: UUID(1), writes: [write(11, accessory: 21, "Hall - Heat Pump")]),
      RoomWrites(roomID: UUID(2), writes: [write(12, accessory: 22, "Study - Radiator")]),
    ]

    #expect(await runner.run(rooms) == ApplyResult(failed: []))
  }

  @Test
  func mergingNamesEachAccessoryOnceInNameOrder() {
    let first = ApplyResult(failed: ["Hall - Lamp 10", "Porch - Lamp"])
    let second = ApplyResult(failed: ["Hall - Lamp 2", "Porch - Lamp"])

    #expect(
      first.merging(second) == ApplyResult(failed: ["Hall - Lamp 2", "Hall - Lamp 10", "Porch - Lamp"])
    )
  }

  @Test
  func aCancelledApplyWritesNothingMore() async throws {
    let runner = makeRunner()
    let room = RoomWrites(
      roomID: UUID(1),
      writes: [write(11, accessory: 21, "Hall - Heat Pump"), write(12, accessory: 21, "Hall - Heat Pump")]
    )
    var writes = fake.writes.makeAsyncIterator()
    let task = Task { await runner.run([room]) }
    let first = try #require(await writes.next())

    task.cancel()
    first.succeed()

    _ = await task.value
    #expect(fake.startedIDs.value == [UUID(11)])
  }
}
