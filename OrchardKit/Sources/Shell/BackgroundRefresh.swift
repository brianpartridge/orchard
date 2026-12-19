import AppletKit
import ComposableArchitecture
@_spi(AppletHost) import Platform
import os

/// Runs each applet's background refresh tasks inside the applet's scope.
///
/// The app registers every task before launch ends. That reads only the
/// manifests, so it prepares no applet. A run prepares the applet's scope if
/// this process has not, the same scope that its screens use.
@MainActor
final class BackgroundRefresh {
  private let host: AppletHost
  private let tasks: BackgroundTasks
  private let logger: Logger

  init(host: AppletHost, tasks: BackgroundTasks, logger: Logger) {
    self.host = host
    self.tasks = tasks
    self.logger = logger
  }

  /// Registers every task in the manifests, then plans the first run of each
  /// one that the system accepted. Call it once, before launch ends.
  ///
  /// - Returns: The work that plans the first runs. The system wants requests
  ///   off the main thread, so it runs after this returns.
  @discardableResult
  func registerAll() -> Task<Void, Never> {
    var registered: [String] = []
    for manifest in host.manifests {
      for task in manifest.backgroundTasks {
        let identifier = manifest.backgroundTaskIdentifier(task)
        let launch = launcher(applet: manifest.id, task: task, identifier: identifier)
        if tasks.register(identifier, launch) {
          registered.append(identifier)
        } else {
          logger.error("The system refused the background task \(identifier, privacy: .public)")
        }
      }
    }
    // Unstructured, because launch cannot wait. It holds no state of the shell.
    return Task { [tasks, logger] in
      for identifier in registered {
        await Self.plan(identifier, tasks: tasks, logger: logger)
      }
    }
  }

  /// The code that the system calls for each run of `task` of the applet `id`.
  ///
  /// It is `nonisolated` because the system calls it on a queue of its own.
  /// The work runs in an unstructured task, because the system's call cannot
  /// wait, and the run's expiration handler cancels it. The expiration handler
  /// runs on the system's queue, so `RunOutcome` decides what the run reports.
  nonisolated func launcher(
    applet id: AppletID,
    task: String,
    identifier: String
  ) -> @Sendable (BackgroundRun) -> Void {
    { [self] run in
      let outcome = RunOutcome(run)
      let work = Task { @MainActor in
        outcome.finish(await self.perform(applet: id, task: task, identifier: identifier))
      }
      run.setExpirationHandler {
        outcome.expire()
        work.cancel()
      }
    }
  }

  /// One run: plans the next run first, so that a run that fails or expires
  /// still has a next one, then does the applet's work in its scope.
  ///
  /// - Returns: Whether the work succeeded.
  private func perform(applet id: AppletID, task: String, identifier: String) async -> Bool {
    await Self.plan(identifier, tasks: tasks, logger: logger)
    do {
      // A run that ended while it planned does not open the applet.
      try Task.checkCancellation()
      try await host.refresh(id, task: task)
      return true
    } catch is CancellationError {
      logger.notice("The system ended the background task \(identifier, privacy: .public)")
      return false
    } catch {
      logger.error(
        "The background task \(identifier, privacy: .public) failed: \(String(describing: error), privacy: .public)"
      )
      return false
    }
  }

  /// Asks the system for the next run of `identifier`. A refusal is logged:
  /// the applet's work does not depend on it.
  private nonisolated static func plan(_ identifier: String, tasks: BackgroundTasks, logger: Logger) async {
    do {
      try await tasks.schedule(identifier)
    } catch {
      logger.error(
        "Could not plan the background task \(identifier, privacy: .public): \(String(describing: error), privacy: .public)"
      )
    }
  }
}

/// What one run reports to the system, decided once.
///
/// The system calls the expiration handler on a queue of its own, while the
/// work ends on the main actor. One lock orders the two: a run that expired
/// before it ended reports failure, and a run reports only once. The system is
/// told outside the lock, so its expiration queue never waits on a call into
/// the system.
final class RunOutcome: Sendable {
  private enum State {
    case running
    case expired
    case reported
  }

  private let run: BackgroundRun
  private let state = LockIsolated(State.running)

  init(_ run: BackgroundRun) {
    self.run = run
  }

  /// Records that the system ended the run. After the report it does nothing.
  func expire() {
    state.withValue { state in
      if state == .running { state = .expired }
    }
  }

  /// Reports the end of the run: `success`, unless the run expired first.
  /// Only the first call reports.
  func finish(_ success: Bool) {
    let report: Bool? = state.withValue { state in
      guard state != .reported else { return nil }
      let report = success && state == .running
      state = .reported
      return report
    }
    if let report { run.complete(report) }
  }
}
