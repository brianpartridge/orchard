import ComposableArchitecture
@_spi(AppletHost) import Platform

/// The system's background task scheduler, recorded. Plans go to `log`, so a
/// test can see them in order with what the applets did.
final class BackgroundTaskRecorder: Sendable {
  private let log: HostLog
  private let registrations = LockIsolated<[String]>([])
  /// Whether the system accepts a registration.
  private let accepts: Bool
  /// What happens while the system takes a plan, after it is recorded.
  private let whilePlanning: @Sendable () -> Void

  init(log: HostLog, accepts: Bool = true, whilePlanning: @escaping @Sendable () -> Void = {}) {
    self.log = log
    self.accepts = accepts
    self.whilePlanning = whilePlanning
  }

  /// Every identifier that the shell registered, in order.
  var registered: [String] { registrations.value }

  var client: BackgroundTasks {
    BackgroundTasks(
      register: { identifier, _ in
        self.registrations.withValue { $0.append(identifier) }
        return self.accepts
      },
      schedule: { identifier in
        self.log.record("plan \(identifier)")
        self.whilePlanning()
      }
    )
  }
}

/// One run that the system started, recorded.
final class RunRecorder: Sendable {
  private let expiry = LockIsolated<(@Sendable () -> Void)?>(nil)
  private let completions = LockIsolated<[Bool]>([])
  private let ended: AsyncStream<Void>
  private let endedContinuation: AsyncStream<Void>.Continuation

  init() {
    (ended, endedContinuation) = AsyncStream.makeStream()
  }

  /// Each `success` that the run gave the system, in order.
  var results: [Bool] { completions.value }

  var run: BackgroundRun {
    BackgroundRun(
      setExpirationHandler: { handler in self.expiry.setValue(handler) },
      complete: { success in
        self.completions.withValue { $0.append(success) }
        self.endedContinuation.finish()
      }
    )
  }

  /// Ends the run early, as the system does when its time is up.
  func expire() {
    guard let handler = expiry.value else {
      reportIssue("The run has no expiration handler")
      return
    }
    handler()
  }

  /// Returns when the run told the system that it ended.
  func waitUntilComplete() async {
    for await _ in ended {}
  }
}
