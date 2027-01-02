import ComposableArchitecture
import Foundation
import HomeKitClient

/// A fake `HomeKitWriter.write` that reports each write on a stream and
/// holds it until the test lets it go.
struct FakeWrites: Sendable {
  /// One call of `write`.
  struct Write: Sendable {
    let id: UUID
    let value: CharacteristicWrite
    /// Gives the caller `nil` to succeed, or the error to throw.
    let answer: CheckedContinuation<(any Error)?, Never>

    func succeed() {
      answer.resume(returning: nil)
    }

    /// Fails as an accessory that does not answer.
    func fail() {
      answer.resume(returning: HomeKitWriteError.failed(code: 4))
    }
  }

  let writes: AsyncStream<Write>
  /// The id of each write, in the order that they started.
  let startedIDs = LockIsolated<[UUID]>([])
  let write: @Sendable (UUID, CharacteristicWrite) async throws -> Void

  init() {
    let (writes, newWrite) = AsyncStream.makeStream(of: Write.self)
    self.writes = writes
    write = { [startedIDs] id, value in
      startedIDs.withValue { $0.append(id) }
      let error = await withCheckedContinuation { newWrite.yield(Write(id: id, value: value, answer: $0)) }
      if let error { throw error }
    }
  }
}
