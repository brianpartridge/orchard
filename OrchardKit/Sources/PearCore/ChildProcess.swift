import Foundation

/// A program that gets only the files and the environment that it is started with.
///
/// `Process` cannot start a program in a new session, or give it a lock.
struct ChildProcess {
  let id: pid_t

  /// - Parameters:
  ///   - executable: A name to find in `PATH`, or a full path.
  ///   - output: The file for the output and the error output.
  ///   - lock: A lock that the program keeps, also after this process ends.
  ///   - startsSession: launchd stops every process in the session of its job. A
  ///     program in its own session goes on.
  static func start(
    _ executable: String,
    _ arguments: [String],
    environment: [String: String],
    directory: String? = nil,
    output: FileHandle,
    lock: RunLock? = nil,
    startsSession: Bool = false
  ) throws -> ChildProcess {
    var files: posix_spawn_file_actions_t?
    try check(posix_spawn_file_actions_init(&files))
    defer { posix_spawn_file_actions_destroy(&files) }
    try check(posix_spawn_file_actions_addopen(&files, 0, "/dev/null", O_RDONLY, 0))
    try check(posix_spawn_file_actions_adddup2(&files, output.fileDescriptor, 1))
    try check(posix_spawn_file_actions_adddup2(&files, output.fileDescriptor, 2))
    if let lock {
      let place = RunLock.inheritedDescriptor
      // A copy of a file to its own number does nothing, so the program would not get it.
      try check(
        lock.descriptor == place
          ? posix_spawn_file_actions_addinherit_np(&files, place)
          : posix_spawn_file_actions_adddup2(&files, lock.descriptor, place)
      )
    }
    if let directory { try check(posix_spawn_file_actions_addchdir(&files, directory)) }

    var attributes: posix_spawnattr_t?
    try check(posix_spawnattr_init(&attributes))
    defer { posix_spawnattr_destroy(&attributes) }
    let flags = POSIX_SPAWN_CLOEXEC_DEFAULT | (startsSession ? POSIX_SPAWN_SETSID : 0)
    try check(posix_spawnattr_setflags(&attributes, Int16(flags)))

    let argumentList = ([executable] + arguments).map { strdup($0) } + [nil]
    let environmentList = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer { (argumentList + environmentList).forEach { free($0) } }
    var id: pid_t = 0
    // Without this, Swift can close the files before the program has them.
    try withExtendedLifetime((output, lock)) {
      try check(posix_spawnp(&id, executable, &files, &attributes, argumentList, environmentList))
    }
    return ChildProcess(id: id)
  }

  /// Copies the output until the program ends, and returns its exit code. It blocks.
  func copyOutput(from pipe: Int32, to write: (Data) throws -> Void) throws -> Int32 {
    var buffer = [UInt8](repeating: 0, count: 65_536)
    var exitCode: Int32?
    do {
      while true {
        // A program in the background can keep the pipe open after this one ends. So
        // look at both, and then read only what is left.
        var file = pollfd(fd: pipe, events: Int16(POLLIN), revents: 0)
        let ready = poll(&file, 1, exitCode == nil ? 1000 : 0)
        if ready < 0, errno != EINTR { throw POSIXError.last }
        if ready > 0 {
          let count = read(pipe, &buffer, buffer.count)
          if count == 0 { break }
          if count > 0 { try write(Data(buffer[..<count])) } else if errno != EINTR { throw POSIXError.last }
        } else if exitCode != nil {
          break
        }
        if exitCode == nil { exitCode = try wait(WNOHANG) }
      }
      if let exitCode { return exitCode }
      while true { if let exitCode = try wait(0) { return exitCode } }
    } catch {
      // Nobody reads its output now, so it may not go on alone.
      if exitCode == nil {
        kill(id, SIGTERM)
        _ = try? wait(0)
      }
      throw error
    }
  }

  /// 128 plus the signal number when a signal stopped it. Nothing when it still runs.
  func wait(_ options: Int32) throws -> Int32? {
    var status: Int32 = 0
    let ended = waitpid(id, &status, options)
    if ended == 0 || (ended < 0 && errno == EINTR) { return nil }
    guard ended == id else { throw POSIXError.last }
    let signal = status & 0x7f
    return signal == 0 ? (status >> 8) & 0xff : 128 + signal
  }

  private static func check(_ code: Int32) throws {
    guard code == 0 else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
  }
}
