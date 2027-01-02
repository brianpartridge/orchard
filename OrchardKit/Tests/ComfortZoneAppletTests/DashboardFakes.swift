import Foundation
import HomeKitClient
import Platform

/// A fake `watch` that reports each call, with the stream that it gave.
struct FakeWatches: Sendable {
  /// One call of `watch`.
  struct Call: Sendable {
    let ids: Set<UUID>
    /// Sends a value to the caller.
    let continuation: AsyncStream<CharacteristicUpdate>.Continuation
    /// Gives one value when the caller stops reading.
    let ended: AsyncStream<Void>
  }

  let calls: AsyncStream<Call>
  let watch: @Sendable (Set<UUID>) -> AsyncStream<CharacteristicUpdate>

  init() {
    let (calls, newCall) = AsyncStream.makeStream(of: Call.self)
    self.calls = calls
    watch = { ids in
      let (updates, continuation) = AsyncStream.makeStream(of: CharacteristicUpdate.self)
      let (ended, end) = AsyncStream.makeStream(of: Void.self)
      continuation.onTermination = { _ in
        end.yield()
        end.finish()
      }
      newCall.yield(Call(ids: ids, continuation: continuation, ended: ended))
      return updates
    }
  }
}

/// A fake `readValue` that reports each read and holds it until the test
/// answers it.
struct FakeReads: Sendable {
  /// One call of `readValue`.
  struct Read: Sendable {
    let id: UUID
    /// Gives the caller its value.
    let answer: CheckedContinuation<CharacteristicValue?, Never>
  }

  let reads: AsyncStream<Read>
  let readValue: @Sendable (UUID) async throws -> CharacteristicValue?

  init() {
    let (reads, newRead) = AsyncStream.makeStream(of: Read.self)
    self.reads = reads
    readValue = { id in
      await withCheckedContinuation { newRead.yield(Read(id: id, answer: $0)) }
    }
  }
}

/// `expandedZones.v1` as JSON, written here and not with the applet's type,
/// so a change of the stored format fails the tests.
struct ExpandedZonesJSON: Codable, Equatable {
  var zoneIDs: [UUID]
}

/// The zones that the key-value store keeps as expanded, or `nil`.
func savedExpandedZoneIDs(in store: KeyValueStore) -> Set<UUID>? {
  store.value(forKey: "expandedZones.v1", default: ExpandedZonesJSON?.none).map { Set($0.zoneIDs) }
}

/// A failed read, as HomeKit gives it.
struct ReadFailure: Error {}
