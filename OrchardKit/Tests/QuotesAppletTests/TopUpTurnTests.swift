import ComposableArchitecture
import Testing

@testable import QuotesApplet

@Suite
struct TopUpTurnTests {
  @Test
  func aTopUpCancelledWhileItWaitsDoesNothing() async throws {
    let turn = TopUpTurn()
    let (started, startedContinuation) = AsyncStream.makeStream(of: Void.self)
    let (release, releaseContinuation) = AsyncStream.makeStream(of: Void.self)
    let secondRan = LockIsolated(false)

    // The first top-up holds the turn until the test releases it.
    let first = Task {
      try await turn.run {
        startedContinuation.yield()
        for await _ in release { break }
      }
    }
    for await _ in started { break }

    // A newer top-up replaces the second before it gets the turn.
    let second = Task {
      try await turn.run { secondRan.setValue(true) }
    }
    second.cancel()
    releaseContinuation.yield()

    try await first.value
    await #expect(throws: CancellationError.self) { try await second.value }
    #expect(!secondRan.value)
  }
}
