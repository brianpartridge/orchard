import Dependencies
import Foundation

#if os(iOS)
  import BackgroundTasks
#endif

/// One run of a background task that the system started.
@_spi(AppletHost) public struct BackgroundRun: Sendable {
  /// Gives the system the code to run when it ends the run early. A second
  /// call replaces the first.
  public var setExpirationHandler: @Sendable (_ handler: @escaping @Sendable () -> Void) -> Void
  /// Tells the system that the run ended. Call it once, also after expiry.
  public var complete: @Sendable (_ success: Bool) -> Void

  public init(
    setExpirationHandler: @escaping @Sendable (_ handler: @escaping @Sendable () -> Void) -> Void,
    complete: @escaping @Sendable (_ success: Bool) -> Void
  ) {
    self.setExpirationHandler = setExpirationHandler
    self.complete = complete
  }
}

/// The system's background task scheduler.
///
/// It is SPI, so an applet cannot import it by accident. The shell registers
/// each applet's tasks and runs them in the applet's scope.
@_spi(AppletHost) public struct BackgroundTasks: Sendable {
  /// Gives the task `identifier` the code that starts each run. The app must
  /// call it before launch ends, and only once for each identifier.
  ///
  /// - Returns: `false` when the system refuses, because `Info.plist` does not
  ///   list `identifier` or the platform has no background tasks.
  public var register:
    @MainActor @Sendable (
      _ identifier: String,
      _ launch: @escaping @Sendable (BackgroundRun) -> Void
    ) -> Bool
  /// Asks the system for a run of the task `identifier`, at a time that it
  /// chooses. It replaces a run of that task that has not started.
  public var schedule: @Sendable (_ identifier: String) async throws -> Void

  public init(
    register:
      @escaping @MainActor @Sendable (
        _ identifier: String,
        _ launch: @escaping @Sendable (BackgroundRun) -> Void
      ) -> Bool,
    schedule: @escaping @Sendable (_ identifier: String) async throws -> Void
  ) {
    self.register = register
    self.schedule = schedule
  }
}

extension BackgroundTasks: DependencyKey {
  /// `BGTaskScheduler` on iPhone, iPad and Mac Catalyst. macOS has none, so
  /// there it registers nothing.
  public static var liveValue: BackgroundTasks {
    #if os(iOS)
      BackgroundTasks(
        register: { identifier, launch in
          BGTaskScheduler.shared.register(
            forTaskWithIdentifier: identifier,
            using: nil,
            launchHandler: launchHandler(launch)
          )
        },
        schedule: { identifier in
          try await BGTaskScheduler.shared.submitTaskRequest(
            BGAppRefreshTaskRequest(identifier: identifier)
          )
        }
      )
    #else
      BackgroundTasks(
        register: { _, _ in false },
        schedule: { _ in }
      )
    #endif
  }

  /// Every call reports an issue. A test that reaches background tasks sets
  /// its own value.
  public static var testValue: BackgroundTasks {
    BackgroundTasks(
      register: { _, _ in
        reportIssue("Unimplemented: BackgroundTasks.register")
        return false
      },
      schedule: { _ in reportIssue("Unimplemented: BackgroundTasks.schedule") }
    )
  }
}

extension DependencyValues {
  @_spi(AppletHost) public var backgroundTasks: BackgroundTasks {
    get { self[BackgroundTasks.self] }
    set { self[BackgroundTasks.self] = newValue }
  }
}

#if os(iOS)
  /// The launch handler of a task, which gives each run to `launch`.
  ///
  /// It is made outside the main actor on purpose: the system calls it on a
  /// queue of its own, and a closure made in `register` would take on the main
  /// actor and stop the app there.
  private func launchHandler(
    _ launch: @escaping @Sendable (BackgroundRun) -> Void
  ) -> @Sendable (BGTask) -> Void {
    { task in
      let task = SystemTask(task)
      launch(
        BackgroundRun(
          setExpirationHandler: { handler in task.task.expirationHandler = handler },
          complete: { success in task.task.setTaskCompleted(success: success) }
        )
      )
    }
  }

  /// A task that the system gave to the launch handler.
  ///
  /// `@unchecked Sendable` is safe: the box only reads its constant, and
  /// `BGTask` is made to be used from any thread. The system calls the launch
  /// handler and the expiration handler on queues of its own, its
  /// `expirationHandler` property is atomic, and Apple's documentation calls
  /// `setTaskCompleted(success:)` from the work's own queue.
  private final class SystemTask: @unchecked Sendable {
    let task: BGTask

    init(_ task: BGTask) {
      self.task = task
    }
  }
#endif
