import Foundation

/// Runs one worker and writes down how it ended. It is the whole of `pear run-worker`.
public struct Supervisor: Sendable {
  public enum Problem: Error, Equatable, CustomStringConvertible {
    case alreadyRuns(String)
    case alreadyEnded(String)

    public var description: String {
      switch self {
      case .alreadyRuns(let id): "Run \(id) has a supervisor already."
      case .alreadyEnded(let id): "Run \(id) ended already."
      }
    }
  }

  var folder: PearFolder
  var config: PearConfig
  var runner: CommandRunner
  var environment: [String: String]
  var claude: String
  var now: @Sendable () -> Date

  public init(
    folder: PearFolder = PearFolder(),
    config: PearConfig = PearConfig(),
    runner: CommandRunner = .live,
    environment: [String: String] = ProcessInfo.processInfo.environment,
    claude: String = "claude",
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.folder = folder
    self.config = config
    self.runner = runner
    self.environment = environment
    self.claude = claude
    self.now = now
  }

  private var store: RunStore { RunStore(folder: folder.runs) }

  // MARK: The starter's side

  /// Starts `pear run-worker` for a saved record, in a session of its own. The
  /// supervisor has the lock from the first moment, so no tick sees a dead run.
  /// - Returns: The process id.
  @discardableResult
  public func start(_ record: RunRecord, pear: String) throws -> pid_t {
    guard let lock = try store.lock(id: record.id) else { throw Problem.alreadyRuns(record.id) }
    let log = try openLog(of: record)
    return try ChildProcess.start(
      pear,
      ["run-worker", record.id],
      environment: environment,
      output: log,
      lock: lock,
      startsSession: true
    ).id
  }

  // MARK: The supervisor's side

  /// Returns when the worker ended, and a tick started.
  public func run(id: String) async throws {
    let record = try await supervise(id: id)
    await startTick(log: record)
  }

  /// - Returns: The record with its end, saved. The lock of the run is free again.
  private func supervise(id: String) async throws -> RunRecord {
    let inherited = RunLock(inheritedFor: try store.file(id: id, "lock"))
    guard let lock = try inherited ?? store.lock(id: id) else { throw Problem.alreadyRuns(id) }
    defer { lock.unlock() }

    var record = try store.load(id: id)
    guard record.endedAt == nil else { throw Problem.alreadyEnded(id) }
    // pear stops a stuck worker through this session. Without one of its own, a signal to the
    // session would reach other programs too.
    if getsid(0) == getpid() {
      record.session = getpid()
      try store.save(record)
    }
    let log = try openLog(of: record)
    do {
      try await runWorker(&record, log)
    } catch {
      // The disk can be full. The record still has to get its end.
      try? log.write(contentsOf: Data("pear: \(error)\n".utf8))
    }
    record.endedAt = now()
    try store.save(record)
    return record
  }

  /// Asks launchd to start the tick job now, so that the next step of the ticket does not wait
  /// for the timed tick. After the lock is free: a tick that saw the lock would take the run for
  /// live and not judge it.
  ///
  /// When a tick runs already, launchd starts none. That tick or the timed one sees the end,
  /// because a tick reads the runs first. A failure only goes to the log, and the timed tick
  /// comes as before.
  private func startTick(log record: RunRecord) async {
    let problem: String
    do {
      let target = "gui/\(getuid())/\(config.tickJob)"
      let result = try await runner.run(Command("/bin/launchctl", ["kickstart", target]))
      guard result.exitCode != 0 else { return }
      problem = result.message
    } catch {
      problem = "\(error)"
    }
    try? openLog(of: record).write(
      contentsOf: Data("pear: launchctl did not start a tick: \(problem)\n".utf8)
    )
  }

  private func runWorker(_ record: inout RunRecord, _ file: FileHandle) async throws {
    try folder.makeConfig()
    // The rules of `main` are public, so the token of a role that only reads can fetch them too.
    let token = try await RobotToken.read(for: record.request.role, config: config, runner: runner)
    let rules = try await WorkerRules.onMain(config: config, folder: folder, token: token, runner: runner)
    let environment = WorkerEnvironment(
      request: record.request,
      folder: folder,
      token: token,
      current: environment
    )

    let attempts = ModelPolicy.attempts(for: record.request.role, isHighRisk: record.isHighRisk)
    let agent = rules.agentModel(for: record.request.role)
    for (index, model) in attempts.enumerated() {
      let choice = ModelPolicy.choice(arguments: model, agent: agent)
      record.requestedModel = choice.model
      record.effort = choice.effort
      let start = try file.seekToEnd()
      var log = WorkerLog(file: file, secret: token)
      let exitCode = try runClaude(record, model, rules, environment, &log)
      record.exitCode = exitCode
      let output = Data(try Data(contentsOf: folder.log(of: record)).dropFirst(Int(start)))
      record.usage = UsageLimit.windows(output: output) ?? record.usage
      record.cost = RunCost.sum(record.cost, RunCost.read(output: output))
      let fallsBack = exitCode != 0 && index + 1 < attempts.count && ModelPolicy.isRefusal(output: output)
      if record.request.role == .critic, !fallsBack { try readVerdict(&record, output, file) }

      guard exitCode != 0 else { return }
      guard fallsBack else {
        // Only for the last try. When Opus did the work, the limit of Fable stopped nothing.
        record.usageLimitEndsAt = UsageLimit.end(output: output)
        return
      }
      record.usedFallbackModel = true
      try store.save(record)
    }
  }

  /// The verdict of the last try counts. When the output has none, the log says why, so that the
  /// end of the log in a comment shows it.
  private func readVerdict(_ record: inout RunRecord, _ output: Data, _ file: FileHandle) throws {
    do {
      record.verdict = try CriticVerdict.read(output: output)
    } catch {
      record.verdict = nil
      try file.write(contentsOf: Data("pear: \(error)\n".utf8))
    }
  }

  private func runClaude(
    _ record: RunRecord,
    _ model: [String],
    _ rules: WorkerRules,
    _ environment: WorkerEnvironment,
    _ log: inout WorkerLog
  ) throws -> Int32 {
    let number = record.request.pullRequest ?? record.request.ticket
    let arguments =
      try ["-p"] + rules.arguments(for: record.request.role) + [
        "--permission-mode", "dontAsk",
        // With the default output, the log is empty until the worker ends.
        "--output-format", "stream-json", "--verbose",
        "--name", "\(record.request.role.rawValue) #\(number)",
      ] + model + [record.prompt]

    let pipe = Pipe()
    // Without this, Swift can close the pipe during the copy.
    defer { withExtendedLifetime(pipe) {} }
    let process = try ChildProcess.start(
      claude,
      arguments,
      environment: environment.values,
      directory: record.worktree,
      output: pipe.fileHandleForWriting
    )
    try pipe.fileHandleForWriting.close()
    // This blocks its thread. The process has nothing else to do.
    let exitCode = try process.copyOutput(from: pipe.fileHandleForReading.fileDescriptor) {
      try log.append($0)
    }
    try log.finish()
    return exitCode
  }

  /// Each write goes to the end, because the starter and the supervisor both write.
  private func openLog(of record: RunRecord) throws -> FileHandle {
    let log = folder.log(of: record)
    try FileManager.default.createDirectory(
      at: log.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    // The sandbox keeps workers out of the logs folder. A link there still may not lead pear
    // to another file.
    let flags = O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC | O_NOFOLLOW_ANY
    let descriptor = open(log.path, flags, 0o600)
    guard descriptor >= 0 else { throw POSIXError.last }
    return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
  }
}
