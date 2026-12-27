import Foundation

public struct Command: Equatable, Sendable {
  /// A name to find in `PATH`, or a full path.
  public var executable: String
  public var arguments: [String]
  /// Text for the command's standard input.
  public var input: String
  /// Variables that the command gets on top of pear's own.
  public var environment: [String: String]
  /// The folder that the command starts in. Nothing for pear's own.
  public var directory: String?
  /// When this is false, the command gets only `environment`, and none of pear's variables.
  public var inheritsEnvironment: Bool

  public init(
    _ executable: String,
    _ arguments: [String] = [],
    input: String = "",
    environment: [String: String] = [:],
    directory: String? = nil,
    inheritsEnvironment: Bool = true
  ) {
    self.executable = executable
    self.arguments = arguments
    self.input = input
    self.environment = environment
    self.directory = directory
    self.inheritsEnvironment = inheritsEnvironment
  }
}

public struct CommandResult: Equatable, Sendable {
  /// 128 plus the signal number when a signal stopped the command, as in a shell.
  public var exitCode: Int32
  public var output: Data
  public var errorOutput: Data

  public init(exitCode: Int32 = 0, output: Data = Data(), errorOutput: Data = Data()) {
    self.exitCode = exitCode
    self.output = output
    self.errorOutput = errorOutput
  }

  var text: String { Self.text(output) }
  /// What the command said about a failure.
  var message: String { Self.text(errorOutput) }

  private static func text(_ data: Data) -> String {
    String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// Every command that pear runs goes through this, so tests can give fixed replies.
public struct CommandRunner: Sendable {
  public var run: @Sendable (Command) async throws -> CommandResult

  public init(run: @escaping @Sendable (Command) async throws -> CommandResult) {
    self.run = run
  }
}

extension CommandRunner {
  /// A command that hangs would keep the lock of the tick, and then pear does nothing.
  public static let live = live(timeLimit: .seconds(60))

  public static func live(timeLimit: Duration) -> CommandRunner {
    live(timeLimit: timeLimit) { try await Task.sleep(for: $0) }
  }

  /// - Parameter wait: Tests give their own, so they do not wait.
  static func live(
    timeLimit: Duration,
    wait: @escaping @Sendable (Duration) async throws -> Void
  ) -> CommandRunner {
    CommandRunner { try await run($0, timeLimit, wait) }
  }

  private static func run(
    _ command: Command,
    _ timeLimit: Duration,
    _ wait: @escaping @Sendable (Duration) async throws -> Void
  ) async throws -> CommandResult {
    let input = try temporaryFile()
    try input.write(contentsOf: Data(command.input.utf8))
    try input.seek(toOffset: 0)
    // Files, not pipes: a full pipe stops a command until someone reads it.
    let output = try temporaryFile()
    let errorOutput = try temporaryFile()

    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/env")
    process.arguments = [command.executable] + command.arguments
    process.environment =
      command.inheritsEnvironment
      ? ProcessInfo.processInfo.environment.merging(command.environment) { $1 } : command.environment
    if let directory = command.directory { process.currentDirectoryURL = URL(filePath: directory) }
    process.standardInput = input
    process.standardOutput = output
    process.standardError = errorOutput

    let (ends, end) = AsyncStream.makeStream(of: Int32.self)
    process.terminationHandler = { process in
      let signalOffset: Int32 = process.terminationReason == .uncaughtSignal ? 128 : 0
      end.yield(signalOffset + process.terminationStatus)
      end.finish()
    }
    try Task.checkCancellation()
    try process.run()

    // A cancelled caller still waits for the end of the command. Without that, the tick can
    // let its lock go while `git` still changes a worktree. A task of its own does this,
    // because a cancelled task cannot wait.
    let (cancellation, cancel) = AsyncStream.makeStream(of: Never.self)
    let supervision = Task { await supervise(process, ends, cancellation, timeLimit, wait) }
    let (exitCode, isLate) = await withTaskCancellationHandler {
      await supervision.value
    } onCancel: {
      cancel.finish()
    }
    try Task.checkCancellation()
    let note = isLate ? Data("pear stopped the command after \(timeLimit).\n".utf8) : Data()
    return CommandResult(
      exitCode: exitCode,
      output: try contents(of: output),
      errorOutput: try contents(of: errorOutput) + note
    )
  }

  /// Waits for the end of a command. Stops it at the time limit or when `cancellation` ends.
  private static func supervise(
    _ process: Process,
    _ ends: AsyncStream<Int32>,
    _ cancellation: AsyncStream<Never>,
    _ timeLimit: Duration,
    _ wait: @escaping @Sendable (Duration) async throws -> Void
  ) async -> (exitCode: Int32, isLate: Bool) {
    await withTaskGroup(of: Int32?.self) { group in
      group.addTask { await ends.first { _ in true } }
      group.addTask {
        guard (try? await wait(timeLimit)) != nil else { return nil }
        process.terminate()
        return nil
      }
      group.addTask {
        for await _ in cancellation {}
        // The end of the command cancels this group, and then there is nothing to stop.
        guard !Task.isCancelled else { return nil }
        process.terminate()
        return nil
      }
      defer { group.cancelAll() }
      var isLate = false
      while let result = await group.next() {
        if let exitCode = result { return (exitCode, isLate) }
        guard !isLate else { continue }
        isLate = true
        // A command can ignore the first signal.
        group.addTask {
          guard (try? await wait(.seconds(5))) != nil, process.isRunning else { return nil }
          kill(process.processIdentifier, SIGKILL)
          return nil
        }
      }
      // Not possible: the first task always gives the exit code.
      return (128 + SIGKILL, isLate)
    }
  }

  /// A file with no name. The system removes it when its last handle closes.
  private static func temporaryFile() throws -> FileHandle {
    guard let file = tmpfile() else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    defer { fclose(file) }
    let descriptor = dup(fileno(file))
    guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
  }

  private static func contents(of file: FileHandle) throws -> Data {
    try file.seek(toOffset: 0)
    return try file.readToEnd() ?? Data()
  }
}
