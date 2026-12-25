/// Runs one top-up of the window at a time, in the order they came.
///
/// A screen and the background refresh can top up at the same moment. Each
/// reads the pending notifications, then cancels and adds. Two at once could
/// both find a day missing, or one could plan with the old settings after the
/// other planned with the new. Here a top-up holds the turn across its awaits.
///
/// An actor alone is not enough: it lets a second call in at each `await`.
actor TopUpTurn {
  private var isTaken = false
  private var waiting: [CheckedContinuation<Void, Never>] = []

  /// Waits for the turn, runs `operation`, and hands the turn to the next
  /// caller. A caller that was cancelled while it waited does not run
  /// `operation`, because a newer top-up replaced it.
  func run(_ operation: @Sendable () async throws -> Void) async throws {
    if isTaken {
      // The caller that hands over the turn keeps `isTaken` set for this one.
      await withCheckedContinuation { waiting.append($0) }
    } else {
      isTaken = true
    }
    defer { handOver() }
    try Task.checkCancellation()
    try await operation()
  }

  private func handOver() {
    if waiting.isEmpty {
      isTaken = false
    } else {
      waiting.removeFirst().resume()
    }
  }
}
