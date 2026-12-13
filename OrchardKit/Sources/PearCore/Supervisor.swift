import Foundation

/// Runs one worker and writes down how it ended. It is the whole of `pear run-worker`.
public struct Supervisor: Sendable {
  public enum Problem: Error, Equatable, CustomStringConvertible {
    case alreadyRuns(String)
    case alreadyEnded(String)
    case noToken(String)

    public var description: String {
      switch self {
      case .alreadyRuns(let id): "Run \(id) has a supervisor already."
      case .alreadyEnded(let id): "Run \(id) ended already."
      case .noToken(let reason): "The token of pear-robot is not in the keychain: \(reason)"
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

  /// Returns when the worker ended.
  public func run(id: String) async throws {
    let inherited = RunLock(inheritedFor: try store.file(id: id, "lock"))
    guard let lock = try inherited ?? store.lock(id: id) else { throw Problem.alreadyRuns(id) }
    defer { lock.unlock() }

    var record = try store.load(id: id)
    guard record.endedAt == nil else { throw Problem.alreadyEnded(id) }
    let log = try openLog(of: record)
    do {
      try await runWorker(&record, log)
    } catch {
      // The disk can be full. The record still has to get its end.
      try? log.write(contentsOf: Data("pear: \(error)\n".utf8))
    }
    record.endedAt = now()
    try store.save(record)
  }

  private func runWorker(_ record: inout RunRecord, _ file: FileHandle) async throws {
    try folder.makeConfig()
    let token = try await token()
    let settings = try await WorkerSettings.onMain(config: config, token: token, runner: runner)
    let environment = WorkerEnvironment(
      request: record.request,
      folder: folder,
      token: token,
      current: environment
    )

    let attempts = ModelPolicy.attempts(for: record.request.role, isHighRisk: record.isHighRisk)
    for (index, model) in attempts.enumerated() {
      let start = try file.seekToEnd()
      var log = WorkerLog(file: file, secret: token)
      let exitCode = try runClaude(record, model, settings, environment, &log)
      record.exitCode = exitCode

      guard exitCode != 0, index + 1 < attempts.count else { return }
      let output = try Data(contentsOf: folder.log(of: record)).dropFirst(Int(start))
      guard ModelPolicy.isRefusal(output: Data(output)) else { return }
      record.usedFallbackModel = true
      try store.save(record)
    }
  }

  private func runClaude(
    _ record: RunRecord,
    _ model: [String],
    _ settings: WorkerSettings,
    _ environment: WorkerEnvironment,
    _ log: inout WorkerLog
  ) throws -> Int32 {
    let number = record.request.pullRequest ?? record.request.ticket
    let arguments =
      [
        "-p", "--agent", record.request.role.rawValue,
        // As text, not as a file, so nothing can change them between the check and the start.
        "--settings", settings.json,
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

  private func token() async throws -> String {
    let result = try await runner.run(
      Command(
        "security",
        ["find-generic-password", "-a", config.robotLogin, "-s", config.tokenService, "-w"]
      )
    )
    guard result.exitCode == 0, !result.text.isEmpty else { throw Problem.noToken(result.message) }
    return result.text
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
